// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title AIForgePlugins
 * @dev Plugin access control and management contract for AI Forge platform
 * @notice Manages plugin availability, pricing, access control, and usage tracking
 * 
 * Key Features:
 * - Dynamic plugin registration and management
 * - Flexible pricing models (free, one-time, subscription, usage-based)
 * - Access control for premium plugins
 * - Usage tracking and analytics
 * - Plugin developer revenue sharing
 * - Plugin versioning and updates
 * - Emergency plugin disabling
 */
contract AIForgePlugins is 
    Initializable, 
    OwnableUpgradeable, 
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable
{
    // =============================================================================
    // STRUCTS & ENUMS
    // =============================================================================

    enum PluginStatus {
        Active,
        Deprecated,
        Disabled
    }

    enum PricingModel {
        Free,           // No cost
        OneTime,        // Single payment for lifetime access
        Subscription,   // Recurring payment
        UsageBased     // Pay per use
    }

    struct Plugin {
        string identifier;          // Unique plugin identifier
        string name;               // Human-readable name
        string description;        // Plugin description
        address developer;         // Plugin developer address
        PricingModel pricingModel; // How the plugin is priced
        uint256 price;            // Price in wei (meaning depends on pricing model)
        PluginStatus status;      // Current plugin status
        uint256 version;          // Plugin version
        uint256 createdAt;        // Creation timestamp
        uint256 updatedAt;        // Last update timestamp
        string[] capabilities;    // List of plugin capabilities
        string metadataHash;      // IPFS/0G Storage hash for additional metadata
    }

    struct UserPluginAccess {
        bool hasAccess;           // Whether user has access
        uint256 purchasedAt;      // When access was purchased
        uint256 expiresAt;        // When access expires (0 for lifetime)
        uint256 usageCount;       // Number of times used
        uint256 lastUsed;         // Last usage timestamp
    }

    struct PluginUsage {
        uint256 totalUsers;       // Total users with access
        uint256 totalUsage;       // Total usage count
        uint256 totalRevenue;     // Total revenue generated
        uint256 activeUsers;      // Active users (used in last 30 days)
    }

    // =============================================================================
    // STATE VARIABLES
    // =============================================================================

    // Plugin registry
    mapping(string => Plugin) public plugins;
    string[] public pluginList;
    mapping(string => bool) public pluginRegistered;
    
    // Access control
    mapping(address => mapping(string => UserPluginAccess)) public userAccess;
    mapping(string => address[]) public pluginUsers;
    
    // Usage tracking
    mapping(string => PluginUsage) public pluginUsage;
    mapping(address => mapping(string => uint256)) public userPluginUsage;
    
    // Developer management
    mapping(address => string[]) public developerPlugins;
    mapping(address => uint256) public developerEarnings;
    
    // Platform settings
    uint256 public platformFeePercentage; // Percentage taken by platform (basis points)
    address public platformTreasury;
    
    // Subscription settings
    uint256 public constant SUBSCRIPTION_DURATION = 30 days;
    uint256 public constant USAGE_TRACKING_PERIOD = 30 days;
    
    // Constants
    uint256 public constant MAX_PLUGIN_NAME_LENGTH = 100;
    uint256 public constant MAX_PLUGIN_DESCRIPTION_LENGTH = 500;
    uint256 public constant MAX_CAPABILITIES = 20;
    uint256 public constant BASIS_POINTS = 10000;

    // =============================================================================
    // EVENTS
    // =============================================================================

    event PluginRegistered(
        string indexed identifier,
        string name,
        address indexed developer,
        PricingModel pricingModel,
        uint256 price
    );

    event PluginUpdated(
        string indexed identifier,
        uint256 newVersion,
        string metadataHash
    );

    event PluginStatusChanged(
        string indexed identifier,
        PluginStatus oldStatus,
        PluginStatus newStatus
    );

    event PluginAccessGranted(
        address indexed user,
        string indexed identifier,
        uint256 paidAmount,
        uint256 expiresAt
    );

    event PluginUsed(
        address indexed user,
        string indexed identifier,
        uint256 usageCount,
        uint256 timestamp
    );

    event PluginRevenueDistributed(
        string indexed identifier,
        address indexed developer,
        uint256 developerAmount,
        uint256 platformAmount
    );

    event DeveloperEarningsWithdrawn(
        address indexed developer,
        uint256 amount
    );

    event PlatformFeeUpdated(
        uint256 oldPercentage,
        uint256 newPercentage
    );

    // =============================================================================
    // MODIFIERS
    // =============================================================================

    modifier pluginExists(string calldata identifier) {
        require(pluginRegistered[identifier], "Plugin does not exist");
        _;
    }

    modifier onlyPluginDeveloper(string calldata identifier) {
        require(plugins[identifier].developer == msg.sender, "Not plugin developer");
        _;
    }

    modifier validPluginData(string calldata name, string calldata description) {
        require(bytes(name).length > 0 && bytes(name).length <= MAX_PLUGIN_NAME_LENGTH, "Invalid name");
        require(bytes(description).length <= MAX_PLUGIN_DESCRIPTION_LENGTH, "Description too long");
        _;
    }

    modifier hasPluginAccess(address user, string calldata identifier) {
        require(_hasValidAccess(user, identifier), "No plugin access");
        _;
    }

    // =============================================================================
    // INITIALIZER
    // =============================================================================

    function initialize(
        address initialOwner,
        address _platformTreasury,
        uint256 _platformFeePercentage
    ) public initializer {
        __Ownable_init(initialOwner);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        
        platformTreasury = _platformTreasury;
        platformFeePercentage = _platformFeePercentage;
        
        // Register default plugins
        _registerDefaultPlugins();
    }

    // =============================================================================
    // PLUGIN MANAGEMENT
    // =============================================================================

    /**
     * @dev Register a new plugin
     * @param identifier Unique plugin identifier
     * @param name Plugin name
     * @param description Plugin description
     * @param pricingModel How the plugin is priced
     * @param price Price in wei
     * @param capabilities List of plugin capabilities
     * @param metadataHash Hash for additional metadata
     */
    function registerPlugin(
        string calldata identifier,
        string calldata name,
        string calldata description,
        PricingModel pricingModel,
        uint256 price,
        string[] calldata capabilities,
        string calldata metadataHash
    ) external whenNotPaused validPluginData(name, description) {
        require(!pluginRegistered[identifier], "Plugin already exists");
        require(bytes(identifier).length > 0, "Invalid identifier");
        require(capabilities.length <= MAX_CAPABILITIES, "Too many capabilities");

        plugins[identifier] = Plugin({
            identifier: identifier,
            name: name,
            description: description,
            developer: msg.sender,
            pricingModel: pricingModel,
            price: price,
            status: PluginStatus.Active,
            version: 1,
            createdAt: block.timestamp,
            updatedAt: block.timestamp,
            capabilities: capabilities,
            metadataHash: metadataHash
        });

        pluginRegistered[identifier] = true;
        pluginList.push(identifier);
        developerPlugins[msg.sender].push(identifier);

        emit PluginRegistered(identifier, name, msg.sender, pricingModel, price);
    }

    /**
     * @dev Update plugin metadata
     * @param identifier Plugin to update
     * @param name New name
     * @param description New description
     * @param capabilities New capabilities
     * @param metadataHash New metadata hash
     */
    function updatePlugin(
        string calldata identifier,
        string calldata name,
        string calldata description,
        string[] calldata capabilities,
        string calldata metadataHash
    ) external pluginExists(identifier) onlyPluginDeveloper(identifier) whenNotPaused 
       validPluginData(name, description) {
        require(capabilities.length <= MAX_CAPABILITIES, "Too many capabilities");

        Plugin storage plugin = plugins[identifier];
        plugin.name = name;
        plugin.description = description;
        plugin.capabilities = capabilities;
        plugin.metadataHash = metadataHash;
        plugin.version++;
        plugin.updatedAt = block.timestamp;

        emit PluginUpdated(identifier, plugin.version, metadataHash);
    }

    /**
     * @dev Update plugin pricing
     * @param identifier Plugin to update
     * @param newPricingModel New pricing model
     * @param newPrice New price
     */
    function updatePluginPricing(
        string calldata identifier,
        PricingModel newPricingModel,
        uint256 newPrice
    ) external pluginExists(identifier) onlyPluginDeveloper(identifier) whenNotPaused {
        Plugin storage plugin = plugins[identifier];
        plugin.pricingModel = newPricingModel;
        plugin.price = newPrice;
        plugin.updatedAt = block.timestamp;
    }

    /**
     * @dev Set plugin status
     * @param identifier Plugin to update
     * @param newStatus New status
     */
    function setPluginStatus(
        string calldata identifier,
        PluginStatus newStatus
    ) external pluginExists(identifier) onlyPluginDeveloper(identifier) whenNotPaused {
        PluginStatus oldStatus = plugins[identifier].status;
        plugins[identifier].status = newStatus;
        plugins[identifier].updatedAt = block.timestamp;

        emit PluginStatusChanged(identifier, oldStatus, newStatus);
    }

    // =============================================================================
    // ACCESS CONTROL
    // =============================================================================

    /**
     * @dev Purchase plugin access
     * @param identifier Plugin to purchase
     */
    function purchasePluginAccess(
        string calldata identifier
    ) external payable nonReentrant pluginExists(identifier) whenNotPaused {
        Plugin storage plugin = plugins[identifier];
        require(plugin.status == PluginStatus.Active, "Plugin not active");

        UserPluginAccess storage access = userAccess[msg.sender][identifier];
        
        // Check if user already has valid access
        if (plugin.pricingModel == PricingModel.OneTime && access.hasAccess) {
            revert("Already has lifetime access");
        }
        
        if (plugin.pricingModel == PricingModel.Subscription && access.expiresAt > block.timestamp) {
            revert("Subscription still active");
        }

        uint256 requiredPayment = plugin.price;
        if (plugin.pricingModel == PricingModel.Free) {
            requiredPayment = 0;
        }

        require(msg.value >= requiredPayment, "Insufficient payment");

        // Refund excess payment
        if (msg.value > requiredPayment) {
            uint256 refund = msg.value - requiredPayment;
            (bool success, ) = payable(msg.sender).call{value: refund}("");
            require(success, "Refund failed");
        }

        // Grant access
        uint256 expiresAt = 0; // Lifetime by default
        if (plugin.pricingModel == PricingModel.Subscription) {
            expiresAt = block.timestamp + SUBSCRIPTION_DURATION;
        }

        if (!access.hasAccess) {
            pluginUsers[identifier].push(msg.sender);
            pluginUsage[identifier].totalUsers++;
        }

        access.hasAccess = true;
        access.purchasedAt = block.timestamp;
        access.expiresAt = expiresAt;

        // Handle revenue distribution
        if (requiredPayment > 0) {
            _distributeRevenue(identifier, requiredPayment);
        }

        pluginUsage[identifier].totalRevenue += requiredPayment;

        emit PluginAccessGranted(msg.sender, identifier, requiredPayment, expiresAt);
    }

    /**
     * @dev Use a plugin (for usage-based pricing and tracking)
     * @param user User using the plugin
     * @param identifier Plugin being used
     */
    function recordPluginUsage(
        address user,
        string calldata identifier
    ) external payable pluginExists(identifier) hasPluginAccess(user, identifier) whenNotPaused {
        // For usage-based plugins, require payment
        if (plugins[identifier].pricingModel == PricingModel.UsageBased) {
            require(msg.value >= plugins[identifier].price, "Insufficient payment for usage");
            _distributeRevenue(identifier, plugins[identifier].price);
            pluginUsage[identifier].totalRevenue += plugins[identifier].price;
        }

        UserPluginAccess storage access = userAccess[user][identifier];
        access.usageCount++;
        access.lastUsed = block.timestamp;

        userPluginUsage[user][identifier]++;
        pluginUsage[identifier].totalUsage++;

        // Update active users count
        if (block.timestamp - access.lastUsed <= USAGE_TRACKING_PERIOD) {
            pluginUsage[identifier].activeUsers++;
        }

        emit PluginUsed(user, identifier, access.usageCount, block.timestamp);
    }

    /**
     * @dev Grant free access to a plugin (admin only)
     * @param user User to grant access
     * @param identifier Plugin identifier
     */
    function grantFreeAccess(
        address user,
        string calldata identifier
    ) external onlyOwner pluginExists(identifier) {
        UserPluginAccess storage access = userAccess[user][identifier];
        
        if (!access.hasAccess) {
            pluginUsers[identifier].push(user);
            pluginUsage[identifier].totalUsers++;
        }

        access.hasAccess = true;
        access.purchasedAt = block.timestamp;
        access.expiresAt = 0; // Lifetime access

        emit PluginAccessGranted(user, identifier, 0, 0);
    }

    // =============================================================================
    // REVENUE MANAGEMENT
    // =============================================================================

    /**
     * @dev Withdraw developer earnings
     */
    function withdrawDeveloperEarnings() external nonReentrant {
        uint256 earnings = developerEarnings[msg.sender];
        require(earnings > 0, "No earnings to withdraw");

        developerEarnings[msg.sender] = 0;
        
        (bool success, ) = payable(msg.sender).call{value: earnings}("");
        require(success, "Transfer failed");

        emit DeveloperEarningsWithdrawn(msg.sender, earnings);
    }

    /**
     * @dev Update platform fee percentage (admin only)
     * @param newPercentage New fee percentage in basis points
     */
    function updatePlatformFee(uint256 newPercentage) external onlyOwner {
        require(newPercentage <= BASIS_POINTS, "Invalid percentage");
        uint256 oldPercentage = platformFeePercentage;
        platformFeePercentage = newPercentage;

        emit PlatformFeeUpdated(oldPercentage, newPercentage);
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @dev Check if user has access to a plugin
     * @param user User address
     * @param identifier Plugin identifier
     * @return hasAccess Whether user has valid access
     */
    function hasAccess(
        address user,
        string calldata identifier
    ) external view pluginExists(identifier) returns (bool) {
        return _hasValidAccess(user, identifier);
    }

    /**
     * @dev Get plugin details
     * @param identifier Plugin identifier
     * @return plugin Plugin struct
     */
    function getPlugin(string calldata identifier) external view pluginExists(identifier) returns (Plugin memory) {
        return plugins[identifier];
    }

    /**
     * @dev Get user's plugin access details
     * @param user User address
     * @param identifier Plugin identifier
     * @return access UserPluginAccess struct
     */
    function getUserAccess(
        address user,
        string calldata identifier
    ) external view pluginExists(identifier) returns (UserPluginAccess memory) {
        return userAccess[user][identifier];
    }

    /**
     * @dev Get plugin usage statistics
     * @param identifier Plugin identifier
     * @return usage PluginUsage struct
     */
    function getPluginUsage(string calldata identifier) external view pluginExists(identifier) returns (PluginUsage memory) {
        return pluginUsage[identifier];
    }

    /**
     * @dev Get all plugins
     * @return identifiers Array of plugin identifiers
     */
    function getAllPlugins() external view returns (string[] memory) {
        return pluginList;
    }

    /**
     * @dev Get plugins by developer
     * @param developer Developer address
     * @return identifiers Array of plugin identifiers
     */
    function getPluginsByDeveloper(address developer) external view returns (string[] memory) {
        return developerPlugins[developer];
    }

    /**
     * @dev Get active plugins with pagination
     * @param offset Starting index
     * @param limit Maximum number of results
     * @return identifiers Array of active plugin identifiers
     * @return total Total number of active plugins
     */
    function getActivePluginsPaginated(
        uint256 offset,
        uint256 limit
    ) external view returns (string[] memory, uint256) {
        require(limit > 0 && limit <= 100, "Invalid limit");
        
        // Count active plugins
        uint256 activeCount = 0;
        for (uint256 i = 0; i < pluginList.length; i++) {
            if (plugins[pluginList[i]].status == PluginStatus.Active) {
                activeCount++;
            }
        }
        
        if (offset >= activeCount) {
            return (new string[](0), activeCount);
        }
        
        uint256 end = offset + limit;
        if (end > activeCount) {
            end = activeCount;
        }
        
        string[] memory result = new string[](end - offset);
        uint256 activeIndex = 0;
        uint256 resultIndex = 0;
        
        for (uint256 i = 0; i < pluginList.length && resultIndex < result.length; i++) {
            if (plugins[pluginList[i]].status == PluginStatus.Active) {
                if (activeIndex >= offset) {
                    result[resultIndex] = pluginList[i];
                    resultIndex++;
                }
                activeIndex++;
            }
        }
        
        return (result, activeCount);
    }

    /**
     * @dev Get active plugins (limited to first 50 for gas efficiency)
     * @return identifiers Array of active plugin identifiers
     */
    function getActivePlugins() external view returns (string[] memory) {
        (string[] memory activePlugins, ) = this.getActivePluginsPaginated(0, 50);
        return activePlugins;
    }

    /**
     * @dev Get user's accessible plugins
     * @param user User address
     * @return identifiers Array of plugin identifiers user has access to
     */
    function getUserAccessiblePlugins(address user) external view returns (string[] memory) {
        uint256 count = 0;
        for (uint256 i = 0; i < pluginList.length; i++) {
            if (_hasValidAccess(user, pluginList[i])) {
                count++;
            }
        }

        string[] memory accessiblePlugins = new string[](count);
        uint256 index = 0;
        for (uint256 i = 0; i < pluginList.length; i++) {
            if (_hasValidAccess(user, pluginList[i])) {
                accessiblePlugins[index] = pluginList[i];
                index++;
            }
        }

        return accessiblePlugins;
    }

    // =============================================================================
    // INTERNAL FUNCTIONS
    // =============================================================================

    function _hasValidAccess(address user, string memory identifier) internal view returns (bool) {
        UserPluginAccess memory access = userAccess[user][identifier];
        Plugin memory plugin = plugins[identifier];
        
        if (!access.hasAccess || plugin.status != PluginStatus.Active) {
            return false;
        }

        // Check expiration for subscription-based plugins
        if (plugin.pricingModel == PricingModel.Subscription && access.expiresAt > 0) {
            return block.timestamp <= access.expiresAt;
        }

        return true;
    }

    function _distributeRevenue(string memory identifier, uint256 amount) internal {
        if (amount == 0) return;

        address developer = plugins[identifier].developer;
        uint256 platformFee = (amount * platformFeePercentage) / BASIS_POINTS;
        uint256 developerAmount = amount - platformFee;

        developerEarnings[developer] += developerAmount;

        // Send platform fee to treasury
        if (platformFee > 0) {
            (bool success, ) = payable(platformTreasury).call{value: platformFee}("");
            require(success, "Platform fee transfer failed");
        }

        emit PluginRevenueDistributed(identifier, developer, developerAmount, platformFee);
    }

    function _registerDefaultPlugins() internal {
        // Register built-in plugins as free
        string[] memory solanaCapabilities = new string[](10);
        solanaCapabilities[0] = "get_balance";
        solanaCapabilities[1] = "get_token_balance";
        solanaCapabilities[2] = "get_transaction_history";
        solanaCapabilities[3] = "get_nft_metadata";
        solanaCapabilities[4] = "get_token_info";
        solanaCapabilities[5] = "get_program_accounts";
        solanaCapabilities[6] = "get_stake_accounts";
        solanaCapabilities[7] = "get_validators";
        solanaCapabilities[8] = "get_block_info";
        solanaCapabilities[9] = "get_token_supply";

        plugins["solana_plugin"] = Plugin({
            identifier: "solana_plugin",
            name: "Solana Blockchain Plugin",
            description: "Access Solana blockchain data and analytics",
            developer: msg.sender,
            pricingModel: PricingModel.Free,
            price: 0,
            status: PluginStatus.Active,
            version: 1,
            createdAt: block.timestamp,
            updatedAt: block.timestamp,
            capabilities: solanaCapabilities,
            metadataHash: ""
        });

        pluginRegistered["solana_plugin"] = true;
        pluginList.push("solana_plugin");

        string[] memory dataCapabilities = new string[](4);
        dataCapabilities[0] = "search_web";
        dataCapabilities[1] = "get_weather";
        dataCapabilities[2] = "get_stock_price";
        dataCapabilities[3] = "get_news";

        plugins["data_plugin"] = Plugin({
            identifier: "data_plugin",
            name: "Real-time Data Plugin",
            description: "Access real-time web data, weather, stocks, and news",
            developer: msg.sender,
            pricingModel: PricingModel.Free,
            price: 0,
            status: PluginStatus.Active,
            version: 1,
            createdAt: block.timestamp,
            updatedAt: block.timestamp,
            capabilities: dataCapabilities,
            metadataHash: ""
        });

        pluginRegistered["data_plugin"] = true;
        pluginList.push("data_plugin");

        string[] memory twitterCapabilities = new string[](3);
        twitterCapabilities[0] = "post_tweet";
        twitterCapabilities[1] = "get_tweets";
        twitterCapabilities[2] = "manage_account";

        plugins["twitter_plugin"] = Plugin({
            identifier: "twitter_plugin",
            name: "Twitter Integration Plugin",
            description: "Post tweets and manage Twitter accounts",
            developer: msg.sender,
            pricingModel: PricingModel.Free,
            price: 0,
            status: PluginStatus.Active,
            version: 1,
            createdAt: block.timestamp,
            updatedAt: block.timestamp,
            capabilities: twitterCapabilities,
            metadataHash: ""
        });

        pluginRegistered["twitter_plugin"] = true;
        pluginList.push("twitter_plugin");
    }

    // =============================================================================
    // ADMIN FUNCTIONS
    // =============================================================================

    /**
     * @dev Emergency disable plugin (admin only)
     * @param identifier Plugin to disable
     */
    function emergencyDisablePlugin(string calldata identifier) external onlyOwner pluginExists(identifier) {
        plugins[identifier].status = PluginStatus.Disabled;
        plugins[identifier].updatedAt = block.timestamp;

        emit PluginStatusChanged(identifier, PluginStatus.Active, PluginStatus.Disabled);
    }

    /**
     * @dev Pause contract (emergency use)
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @dev Unpause contract
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    // =============================================================================
    // UPGRADE FUNCTION
    // =============================================================================

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    // =============================================================================
    // VERSION
    // =============================================================================

    function version() external pure returns (string memory) {
        return "1.0.0";
    }
}
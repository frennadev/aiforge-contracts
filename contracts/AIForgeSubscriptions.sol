// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title AIForgeSubscriptions
 * @dev Manages subscription tiers and plugin usage limits for AI Forge platform
 */
contract AIForgeSubscriptions is 
    Initializable, 
    OwnableUpgradeable, 
    UUPSUpgradeable, 
    ReentrancyGuardUpgradeable, 
    PausableUpgradeable 
{
    // =============================================================================
    // ENUMS
    // =============================================================================

    enum SubscriptionTier {
        Free,       // 0 - Basic access with strict limits
        Standard,   // 1 - Professional tier with moderate limits  
        Premium,    // 2 - Power user tier with high limits
        Enterprise  // 3 - Unlimited access with custom features
    }

    // =============================================================================
    // STRUCTS
    // =============================================================================

    struct UserSubscription {
        SubscriptionTier tier;          // Current subscription tier
        uint256 expiresAt;             // Subscription expiration timestamp (0 for free)
        uint256 subscribedAt;          // When subscription started
        uint256 lastPaymentAt;         // Last payment timestamp
        bool isActive;                 // Whether subscription is currently active
        bool autoRenew;                // Whether to auto-renew subscription
        uint256 totalPaid;             // Total amount paid for subscriptions
    }

    struct PluginLimits {
        uint256 dailyLimit;            // Maximum daily usage
        uint256 hourlyLimit;           // Maximum hourly usage  
        uint256 monthlyLimit;          // Maximum monthly usage
        bool requiresSubscription;     // Whether plugin requires paid subscription
        SubscriptionTier minimumTier;  // Minimum tier required for access
        uint256 costPerUse;           // Additional cost per use (for usage-based)
    }

    struct UsageRecord {
        uint256 dailyCount;            // Current daily usage count
        uint256 hourlyCount;           // Current hourly usage count
        uint256 monthlyCount;          // Current monthly usage count
        uint256 lastResetDaily;        // Last daily reset timestamp
        uint256 lastResetHourly;       // Last hourly reset timestamp
        uint256 lastResetMonthly;      // Last monthly reset timestamp
        uint256 totalUsage;            // All-time usage count
        uint256 lastUsed;              // Last usage timestamp
    }

    struct TierPricing {
        uint256 monthlyPrice;          // Monthly subscription price in wei
        uint256 annualPrice;           // Annual subscription price in wei (with discount)
        bool isActive;                 // Whether this tier is available for purchase
        string name;                   // Tier display name
        string description;            // Tier description
    }

    // =============================================================================
    // STATE VARIABLES
    // =============================================================================

    // User subscriptions
    mapping(address => UserSubscription) public userSubscriptions;
    
    // Plugin limits by tier: pluginId => tier => limits
    mapping(string => mapping(uint8 => PluginLimits)) public pluginLimits;
    
    // User usage tracking: user => pluginId => usage
    mapping(address => mapping(string => UsageRecord)) public userPluginUsage;
    
    // Tier pricing configuration
    mapping(uint8 => TierPricing) public tierPricing;
    
    // Platform settings
    address public platformTreasury;
    uint256 public gracePeriodDays;        // Days after expiration before access is revoked
    bool public subscriptionsEnabled;      // Global subscription system toggle
    
    // Analytics
    mapping(uint8 => uint256) public subscriberCountByTier;
    mapping(string => uint256) public totalPluginUsage;
    uint256 public totalSubscriptionRevenue;
    uint256 public totalActiveSubscribers;

    // =============================================================================
    // EVENTS
    // =============================================================================

    event SubscriptionPurchased(
        address indexed user, 
        SubscriptionTier tier, 
        uint256 duration, 
        uint256 amount, 
        uint256 expiresAt
    );
    
    event SubscriptionUpgraded(
        address indexed user, 
        SubscriptionTier fromTier, 
        SubscriptionTier toTier, 
        uint256 expiresAt
    );
    
    event SubscriptionExpired(address indexed user, SubscriptionTier tier);
    
    event PluginUsageRecorded(
        address indexed user, 
        string indexed pluginId, 
        uint256 dailyCount, 
        uint256 monthlyCount
    );
    
    event PluginLimitsUpdated(
        string indexed pluginId, 
        SubscriptionTier tier, 
        uint256 dailyLimit, 
        uint256 hourlyLimit
    );
    
    event TierPricingUpdated(SubscriptionTier tier, uint256 monthlyPrice, uint256 annualPrice);

    // =============================================================================
    // ERRORS
    // =============================================================================

    error SubscriptionRequired();
    error InsufficientTier();
    error DailyLimitExceeded();
    error HourlyLimitExceeded();
    error MonthlyLimitExceeded();
    error InvalidTier();
    error InvalidPluginId();
    error SubscriptionExpiredError();
    error InsufficientPayment();
    error SubscriptionsDisabled();

    // =============================================================================
    // INITIALIZER
    // =============================================================================

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address initialOwner,
        address _platformTreasury
    ) initializer public {
        __Ownable_init(initialOwner);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        
        platformTreasury = _platformTreasury;
        gracePeriodDays = 7;
        subscriptionsEnabled = true;
        
        // Initialize default tier pricing (in wei)
        tierPricing[uint8(SubscriptionTier.Free)] = TierPricing({
            monthlyPrice: 0,
            annualPrice: 0,
            isActive: true,
            name: "Free",
            description: "Basic access with limited plugin usage"
        });
        
        tierPricing[uint8(SubscriptionTier.Standard)] = TierPricing({
            monthlyPrice: 19 ether, // 19 0G tokens
            annualPrice: 190 ether, // 10 months price for annual
            isActive: true,
            name: "Standard",
            description: "Professional tier with enhanced plugin access"
        });
        
        tierPricing[uint8(SubscriptionTier.Premium)] = TierPricing({
            monthlyPrice: 49 ether, // 49 0G tokens
            annualPrice: 490 ether, // 10 months price for annual
            isActive: true,
            name: "Premium",
            description: "Power user tier with high limits and exclusive plugins"
        });
        
        tierPricing[uint8(SubscriptionTier.Enterprise)] = TierPricing({
            monthlyPrice: 199 ether, // 199 0G tokens
            annualPrice: 1990 ether, // 10 months price for annual
            isActive: true,
            name: "Enterprise",
            description: "Unlimited access with custom integrations"
        });
    }

    // =============================================================================
    // MODIFIERS
    // =============================================================================

    modifier onlyActiveSubscription(address user) {
        UserSubscription memory sub = userSubscriptions[user];
        if (sub.tier != SubscriptionTier.Free && 
            (sub.expiresAt < block.timestamp || !sub.isActive)) {
            revert SubscriptionExpiredError();
        }
        _;
    }

    modifier subscriptionsActive() {
        if (!subscriptionsEnabled) revert SubscriptionsDisabled();
        _;
    }

    // =============================================================================
    // EXTERNAL FUNCTIONS - SUBSCRIPTION MANAGEMENT
    // =============================================================================

    /**
     * @dev Purchase or upgrade subscription
     * @param tier The subscription tier to purchase
     * @param isAnnual Whether to purchase annual subscription (with discount)
     */
    function purchaseSubscription(
        SubscriptionTier tier,
        bool isAnnual
    ) external payable nonReentrant whenNotPaused subscriptionsActive {
        if (tier == SubscriptionTier.Free) revert InvalidTier();
        
        TierPricing memory pricing = tierPricing[uint8(tier)];
        if (!pricing.isActive) revert InvalidTier();
        
        uint256 requiredPayment = isAnnual ? pricing.annualPrice : pricing.monthlyPrice;
        if (msg.value < requiredPayment) revert InsufficientPayment();
        
        UserSubscription storage userSub = userSubscriptions[msg.sender];
        SubscriptionTier previousTier = userSub.tier;
        
        // Calculate subscription duration
        uint256 duration = isAnnual ? 365 days : 30 days;
        uint256 newExpiresAt = block.timestamp + duration;
        
        // If user has existing subscription, extend from current expiration
        if (userSub.isActive && userSub.expiresAt > block.timestamp) {
            newExpiresAt = userSub.expiresAt + duration;
        }
        
        // Update subscription
        userSub.tier = tier;
        userSub.expiresAt = newExpiresAt;
        userSub.subscribedAt = block.timestamp;
        userSub.lastPaymentAt = block.timestamp;
        userSub.isActive = true;
        userSub.autoRenew = true;
        userSub.totalPaid += msg.value;
        
        // Update analytics
        if (previousTier != tier) {
            if (previousTier != SubscriptionTier.Free) {
                subscriberCountByTier[uint8(previousTier)]--;
            }
            subscriberCountByTier[uint8(tier)]++;
            
            if (previousTier == SubscriptionTier.Free) {
                totalActiveSubscribers++;
            }
        }
        
        totalSubscriptionRevenue += msg.value;
        
        // Transfer payment to treasury
        (bool success, ) = platformTreasury.call{value: msg.value}("");
        require(success, "Payment transfer failed");
        
        // Refund excess payment
        if (msg.value > requiredPayment) {
            (bool refundSuccess, ) = msg.sender.call{value: msg.value - requiredPayment}("");
            require(refundSuccess, "Refund failed");
        }
        
        if (previousTier == SubscriptionTier.Free) {
            emit SubscriptionPurchased(msg.sender, tier, duration, requiredPayment, newExpiresAt);
        } else {
            emit SubscriptionUpgraded(msg.sender, previousTier, tier, newExpiresAt);
        }
    }

    /**
     * @dev Cancel subscription (stops auto-renewal)
     */
    function cancelSubscription() external {
        UserSubscription storage userSub = userSubscriptions[msg.sender];
        userSub.autoRenew = false;
    }

    /**
     * @dev Check if user can use a specific plugin
     * @param user User address
     * @param pluginId Plugin identifier
     * @return canUse Whether user can use the plugin
     * @return reason Reason if access is denied
     */
    function checkPluginAccess(
        address user,
        string calldata pluginId
    ) external view returns (bool canUse, string memory reason) {
        UserSubscription memory userSub = userSubscriptions[user];
        
        // Check if subscription is active
        if (userSub.tier != SubscriptionTier.Free && 
            (userSub.expiresAt < block.timestamp || !userSub.isActive)) {
            return (false, "Subscription expired");
        }
        
        PluginLimits memory limits = pluginLimits[pluginId][uint8(userSub.tier)];
        
        // Check if plugin requires subscription
        if (limits.requiresSubscription && userSub.tier == SubscriptionTier.Free) {
            return (false, "Subscription required");
        }
        
        // Check minimum tier requirement
        if (userSub.tier < limits.minimumTier) {
            return (false, "Higher tier required");
        }
        
        UsageRecord memory usage = userPluginUsage[user][pluginId];
        
        // Check daily limits
        if (_shouldResetDaily(usage.lastResetDaily)) {
            // Reset would happen, so usage would be 0
        } else if (usage.dailyCount >= limits.dailyLimit && limits.dailyLimit > 0) {
            return (false, "Daily limit exceeded");
        }
        
        // Check hourly limits
        if (_shouldResetHourly(usage.lastResetHourly)) {
            // Reset would happen, so usage would be 0
        } else if (usage.hourlyCount >= limits.hourlyLimit && limits.hourlyLimit > 0) {
            return (false, "Hourly limit exceeded");
        }
        
        // Check monthly limits
        if (_shouldResetMonthly(usage.lastResetMonthly)) {
            // Reset would happen, so usage would be 0
        } else if (usage.monthlyCount >= limits.monthlyLimit && limits.monthlyLimit > 0) {
            return (false, "Monthly limit exceeded");
        }
        
        return (true, "");
    }

    /**
     * @dev Record plugin usage (called by plugin system)
     * @param user User address
     * @param pluginId Plugin identifier
     */
    function recordPluginUsage(
        address user,
        string calldata pluginId
    ) external onlyOwner {
        UsageRecord storage usage = userPluginUsage[user][pluginId];
        
        // Reset counters if needed
        if (_shouldResetDaily(usage.lastResetDaily)) {
            usage.dailyCount = 0;
            usage.lastResetDaily = block.timestamp;
        }
        
        if (_shouldResetHourly(usage.lastResetHourly)) {
            usage.hourlyCount = 0;
            usage.lastResetHourly = block.timestamp;
        }
        
        if (_shouldResetMonthly(usage.lastResetMonthly)) {
            usage.monthlyCount = 0;
            usage.lastResetMonthly = block.timestamp;
        }
        
        // Increment usage counters
        usage.dailyCount++;
        usage.hourlyCount++;
        usage.monthlyCount++;
        usage.totalUsage++;
        usage.lastUsed = block.timestamp;
        
        // Update global plugin usage
        totalPluginUsage[pluginId]++;
        
        emit PluginUsageRecorded(user, pluginId, usage.dailyCount, usage.monthlyCount);
    }

    // =============================================================================
    // EXTERNAL FUNCTIONS - ADMIN
    // =============================================================================

    /**
     * @dev Set plugin limits for a specific tier
     * @param pluginId Plugin identifier
     * @param tier Subscription tier
     * @param dailyLimit Daily usage limit (0 for unlimited)
     * @param hourlyLimit Hourly usage limit (0 for unlimited)
     * @param monthlyLimit Monthly usage limit (0 for unlimited)
     * @param requiresSubscription Whether plugin requires paid subscription
     * @param minimumTier Minimum tier required for access
     */
    function setPluginLimits(
        string calldata pluginId,
        SubscriptionTier tier,
        uint256 dailyLimit,
        uint256 hourlyLimit,
        uint256 monthlyLimit,
        bool requiresSubscription,
        SubscriptionTier minimumTier
    ) external onlyOwner {
        pluginLimits[pluginId][uint8(tier)] = PluginLimits({
            dailyLimit: dailyLimit,
            hourlyLimit: hourlyLimit,
            monthlyLimit: monthlyLimit,
            requiresSubscription: requiresSubscription,
            minimumTier: minimumTier,
            costPerUse: 0
        });
        
        emit PluginLimitsUpdated(pluginId, tier, dailyLimit, hourlyLimit);
    }

    /**
     * @dev Update tier pricing
     * @param tier Subscription tier
     * @param monthlyPrice Monthly price in wei
     * @param annualPrice Annual price in wei
     */
    function updateTierPricing(
        SubscriptionTier tier,
        uint256 monthlyPrice,
        uint256 annualPrice,
        string calldata name,
        string calldata description
    ) external onlyOwner {
        tierPricing[uint8(tier)] = TierPricing({
            monthlyPrice: monthlyPrice,
            annualPrice: annualPrice,
            isActive: true,
            name: name,
            description: description
        });
        
        emit TierPricingUpdated(tier, monthlyPrice, annualPrice);
    }

    /**
     * @dev Toggle subscription system
     * @param enabled Whether subscriptions are enabled
     */
    function setSubscriptionsEnabled(bool enabled) external onlyOwner {
        subscriptionsEnabled = enabled;
    }

    /**
     * @dev Set platform treasury address
     * @param _platformTreasury New treasury address
     */
    function setPlatformTreasury(address _platformTreasury) external onlyOwner {
        require(_platformTreasury != address(0), "Invalid treasury address");
        platformTreasury = _platformTreasury;
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @dev Get user's current subscription info
     * @param user User address
     * @return subscription User's subscription details
     */
    function getUserSubscription(address user) external view returns (UserSubscription memory) {
        return userSubscriptions[user];
    }

    /**
     * @dev Get plugin limits for a specific tier
     * @param pluginId Plugin identifier
     * @param tier Subscription tier
     * @return limits Plugin limits for the tier
     */
    function getPluginLimits(
        string calldata pluginId,
        SubscriptionTier tier
    ) external view returns (PluginLimits memory) {
        return pluginLimits[pluginId][uint8(tier)];
    }

    /**
     * @dev Get user's plugin usage
     * @param user User address
     * @param pluginId Plugin identifier
     * @return usage User's usage record for the plugin
     */
    function getUserPluginUsage(
        address user,
        string calldata pluginId
    ) external view returns (UsageRecord memory) {
        return userPluginUsage[user][pluginId];
    }

    /**
     * @dev Get tier pricing information
     * @param tier Subscription tier
     * @return pricing Tier pricing details
     */
    function getTierPricing(SubscriptionTier tier) external view returns (TierPricing memory) {
        return tierPricing[uint8(tier)];
    }

    // =============================================================================
    // INTERNAL FUNCTIONS
    // =============================================================================

    function _shouldResetDaily(uint256 lastReset) internal view returns (bool) {
        return lastReset == 0 || (block.timestamp - lastReset) >= 1 days;
    }

    function _shouldResetHourly(uint256 lastReset) internal view returns (bool) {
        return lastReset == 0 || (block.timestamp - lastReset) >= 1 hours;
    }

    function _shouldResetMonthly(uint256 lastReset) internal view returns (bool) {
        return lastReset == 0 || (block.timestamp - lastReset) >= 30 days;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    /**
     * @dev Get contract version
     * @return Version string
     */
    function version() external pure returns (string memory) {
        return "1.0.0";
    }
}

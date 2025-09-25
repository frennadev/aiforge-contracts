// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title AIForgeAdmin
 * @dev Simple multi-admin management contract for AI Forge platform
 * @notice Manages admin wallets that can control platform contracts and settings
 * 
 * Key Features:
 * - Add/remove admin wallets
 * - Platform parameter management
 * - Emergency pause functionality
 * - Fee management across all contracts
 * - Simple and efficient admin controls
 */
contract AIForgeAdmin is 
    Initializable, 
    OwnableUpgradeable, 
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable
{
    // =============================================================================
    // STATE VARIABLES
    // =============================================================================

    // Admin management
    mapping(address => bool) public isAdmin;
    address[] public adminList;
    uint256 public adminCount;
    
    // Contract references
    address public agentRegistry;
    address public paymentsContract;
    address public pluginsContract;
    
    // Platform settings
    mapping(string => uint256) public platformParameters;
    mapping(string => bool) public parameterExists;
    
    // Emergency settings
    bool public emergencyPause;
    
    // Constants
    uint256 public constant MAX_ADMINS = 10;

    // =============================================================================
    // EVENTS
    // =============================================================================

    event AdminAdded(address indexed admin, address indexed addedBy);
    event AdminRemoved(address indexed admin, address indexed removedBy);
    
    event PlatformParameterUpdated(
        string indexed parameter,
        uint256 oldValue,
        uint256 newValue,
        address indexed updatedBy
    );

    event ContractReferenceUpdated(
        string indexed contractName,
        address indexed oldAddress,
        address indexed newAddress
    );

    event EmergencyPauseToggled(bool paused, address indexed triggeredBy);

    // =============================================================================
    // MODIFIERS
    // =============================================================================

    modifier onlyAdmin() {
        require(isAdmin[msg.sender] || msg.sender == owner(), "Not an admin");
        _;
    }

    modifier validAddress(address addr) {
        require(addr != address(0), "Invalid address");
        _;
    }

    // =============================================================================
    // INITIALIZER
    // =============================================================================

    function initialize(
        address initialOwner,
        address[] memory initialAdmins
    ) public initializer {
        __Ownable_init(initialOwner);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        
        require(initialAdmins.length <= MAX_ADMINS, "Too many initial admins");

        // Set up initial admins
        for (uint256 i = 0; i < initialAdmins.length; i++) {
            require(initialAdmins[i] != address(0), "Invalid admin address");
            require(!isAdmin[initialAdmins[i]], "Duplicate admin");
            
            adminList.push(initialAdmins[i]);
            isAdmin[initialAdmins[i]] = true;
        }
        adminCount = initialAdmins.length;

        emergencyPause = false;

        // Initialize default platform parameters
        _initializePlatformParameters();
    }

    // =============================================================================
    // ADMIN MANAGEMENT
    // =============================================================================

    /**
     * @dev Add a new admin wallet
     * @param newAdmin Address to add as admin
     */
    function addAdmin(address newAdmin) external onlyOwner validAddress(newAdmin) {
        require(!isAdmin[newAdmin], "Already an admin");
        require(adminCount < MAX_ADMINS, "Too many admins");

        adminList.push(newAdmin);
        isAdmin[newAdmin] = true;
        adminCount++;

        emit AdminAdded(newAdmin, msg.sender);
    }

    /**
     * @dev Remove an admin wallet
     * @param admin Address to remove from admins
     */
    function removeAdmin(address admin) external onlyOwner {
        require(isAdmin[admin], "Not an admin");
        require(adminCount > 1, "Cannot remove last admin");

        isAdmin[admin] = false;
        adminCount--;

        // Remove from admin list
        for (uint256 i = 0; i < adminList.length; i++) {
            if (adminList[i] == admin) {
                adminList[i] = adminList[adminList.length - 1];
                adminList.pop();
                break;
            }
        }

        emit AdminRemoved(admin, msg.sender);
    }

    // =============================================================================
    // PLATFORM MANAGEMENT
    // =============================================================================

    /**
     * @dev Update platform parameter
     * @param parameter Parameter name
     * @param value New value
     */
    function updatePlatformParameter(
        string calldata parameter,
        uint256 value
    ) external onlyAdmin {
        uint256 oldValue = platformParameters[parameter];
        platformParameters[parameter] = value;
        
        if (!parameterExists[parameter]) {
            parameterExists[parameter] = true;
        }

        emit PlatformParameterUpdated(parameter, oldValue, value, msg.sender);
    }

    /**
     * @dev Update contract references
     * @param _agentRegistry Agent registry contract address
     * @param _paymentsContract Payments contract address
     * @param _pluginsContract Plugins contract address
     */
    function updateContractReferences(
        address _agentRegistry,
        address _paymentsContract,
        address _pluginsContract
    ) external onlyAdmin {
        if (_agentRegistry != agentRegistry) {
            emit ContractReferenceUpdated("AgentRegistry", agentRegistry, _agentRegistry);
            agentRegistry = _agentRegistry;
        }
        
        if (_paymentsContract != paymentsContract) {
            emit ContractReferenceUpdated("PaymentsContract", paymentsContract, _paymentsContract);
            paymentsContract = _paymentsContract;
        }
        
        if (_pluginsContract != pluginsContract) {
            emit ContractReferenceUpdated("PluginsContract", pluginsContract, _pluginsContract);
            pluginsContract = _pluginsContract;
        }
    }

    // =============================================================================
    // FEE MANAGEMENT HELPERS
    // =============================================================================

    /**
     * @dev Update fee in payments contract (helper function)
     * @param operation The operation to update
     * @param newAmount New fee amount in wei
     * @param enabled Whether the fee is enabled
     */
    function updateFee(
        string calldata operation,
        uint256 newAmount,
        bool enabled
    ) external onlyAdmin {
        require(paymentsContract != address(0), "Payments contract not set");
        
        // Call the payments contract to update fee
        (bool success, ) = paymentsContract.call(
            abi.encodeWithSignature("updateFee(string,uint256,bool)", operation, newAmount, enabled)
        );
        require(success, "Failed to update fee");
    }

    /**
     * @dev Toggle fee enabled/disabled status
     * @param operation The operation to toggle
     * @param enabled New enabled status
     */
    function toggleFee(
        string calldata operation,
        bool enabled
    ) external onlyAdmin {
        require(paymentsContract != address(0), "Payments contract not set");
        
        (bool success, ) = paymentsContract.call(
            abi.encodeWithSignature("toggleFee(string,bool)", operation, enabled)
        );
        require(success, "Failed to toggle fee");
    }

    /**
     * @dev Emergency disable all fees
     * @param disabled Whether to disable all fees
     */
    function setEmergencyFeeDisabled(bool disabled) external onlyAdmin {
        require(paymentsContract != address(0), "Payments contract not set");
        
        (bool success, ) = paymentsContract.call(
            abi.encodeWithSignature("setEmergencyFeeDisabled(bool)", disabled)
        );
        require(success, "Failed to set emergency fee status");
    }

    // =============================================================================
    // EMERGENCY FUNCTIONS
    // =============================================================================

    /**
     * @dev Emergency pause all platform operations
     */
    function emergencyPauseAll() external onlyAdmin {
        emergencyPause = true;
        _pause();

        // Pause all connected contracts
        if (agentRegistry != address(0)) {
            (bool success, ) = agentRegistry.call(abi.encodeWithSignature("pause()"));
            // Don't require success in case contract doesn't have pause
        }
        
        if (paymentsContract != address(0)) {
            (bool success, ) = paymentsContract.call(abi.encodeWithSignature("pause()"));
            // Don't require success in case contract doesn't have pause
        }
        
        if (pluginsContract != address(0)) {
            (bool success, ) = pluginsContract.call(abi.encodeWithSignature("pause()"));
            // Don't require success in case contract doesn't have pause
        }

        emit EmergencyPauseToggled(true, msg.sender);
    }

    /**
     * @dev Emergency unpause all platform operations
     */
    function emergencyUnpause() external onlyAdmin {
        emergencyPause = false;
        _unpause();

        // Unpause all connected contracts
        if (agentRegistry != address(0)) {
            (bool success, ) = agentRegistry.call(abi.encodeWithSignature("unpause()"));
            // Don't require success in case contract doesn't have pause
        }
        
        if (paymentsContract != address(0)) {
            (bool success, ) = paymentsContract.call(abi.encodeWithSignature("unpause()"));
            // Don't require success in case contract doesn't have pause
        }
        
        if (pluginsContract != address(0)) {
            (bool success, ) = pluginsContract.call(abi.encodeWithSignature("unpause()"));
            // Don't require success in case contract doesn't have pause
        }

        emit EmergencyPauseToggled(false, msg.sender);
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @dev Get all admin addresses
     * @return Array of admin addresses
     */
    function getAllAdmins() external view returns (address[] memory) {
        return adminList;
    }

    /**
     * @dev Get platform parameter value
     * @param parameter Parameter name
     * @return Parameter value
     */
    function getPlatformParameter(string calldata parameter) external view returns (uint256) {
        return platformParameters[parameter];
    }

    /**
     * @dev Get admin statistics
     * @return totalAdmins Current number of admins
     * @return emergencyPaused Whether emergency pause is active
     */
    function getAdminStats() external view returns (
        uint256 totalAdmins,
        bool emergencyPaused
    ) {
        return (adminCount, emergencyPause);
    }

    /**
     * @dev Check if address is admin or owner
     * @param addr Address to check
     * @return Whether address has admin privileges
     */
    function hasAdminAccess(address addr) external view returns (bool) {
        return isAdmin[addr] || addr == owner();
    }

    // =============================================================================
    // INTERNAL FUNCTIONS
    // =============================================================================

    function _initializePlatformParameters() internal {
        // Initialize default platform parameters
        platformParameters["max_agents_per_user"] = 1000;
        parameterExists["max_agents_per_user"] = true;

        platformParameters["max_plugins_per_agent"] = 20;
        parameterExists["max_plugins_per_agent"] = true;

        platformParameters["platform_fee_percentage"] = 1000; // 10%
        parameterExists["platform_fee_percentage"] = true;

        platformParameters["min_agent_name_length"] = 3;
        parameterExists["min_agent_name_length"] = true;

        platformParameters["max_agent_name_length"] = 100;
        parameterExists["max_agent_name_length"] = true;
    }

    // =============================================================================
    // ADMIN FUNCTIONS
    // =============================================================================

    /**
     * @dev Pause contract (admin only)
     */
    function pause() external onlyAdmin {
        _pause();
    }

    /**
     * @dev Unpause contract (admin only)
     */
    function unpause() external onlyAdmin {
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

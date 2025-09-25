// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title AIForgePayments
 * @dev Payment processing contract for AI Forge platform on 0G Chain
 * @notice Handles all fee collection, processing, and distribution for AI Forge operations
 * 
 * Key Features:
 * - Dynamic fee management with governance control
 * - Multiple payment operations (creation, public listing, updates, plugins)
 * - Revenue sharing between platform, creators, and plugin developers
 * - Emergency fee disabling capabilities
 * - Transparent fee tracking and analytics
 * - Upgradeable architecture for future enhancements
 */
contract AIForgePayments is 
    Initializable, 
    OwnableUpgradeable, 
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable
{
    // =============================================================================
    // STRUCTS & ENUMS
    // =============================================================================

    struct FeeStructure {
        uint256 amount;           // Fee amount in wei
        bool enabled;            // Whether fee is currently active
        uint256 lastUpdated;     // Timestamp of last update
        address recipient;       // Fee recipient (if different from platform)
    }

    struct PaymentRecord {
        address payer;           // Who paid the fee
        string operation;        // What operation was paid for
        uint256 amount;          // Amount paid in wei
        uint256 timestamp;       // When payment was made
        uint256 agentId;         // Related agent ID (if applicable)
        string pluginId;         // Related plugin ID (if applicable)
    }

    struct RevenueShare {
        uint256 platformShare;   // Percentage to platform (basis points)
        uint256 creatorShare;    // Percentage to creator (basis points)
        uint256 pluginDevShare;  // Percentage to plugin developer (basis points)
    }

    // =============================================================================
    // STATE VARIABLES
    // =============================================================================

    // Fee management
    mapping(string => FeeStructure) public fees;
    string[] public feeOperations;
    
    // Payment tracking
    PaymentRecord[] public paymentHistory;
    mapping(address => uint256[]) public userPayments;
    mapping(uint256 => uint256[]) public agentPayments;
    
    // Revenue sharing
    RevenueShare public revenueShare;
    mapping(address => uint256) public creatorEarnings;
    mapping(address => uint256) public pluginDevEarnings;
    uint256 public platformEarnings;
    
    // Platform settings
    address public platformTreasury;
    bool public emergencyFeeDisabled;
    
    // Rate limiting
    mapping(address => uint256) public lastPaymentTime;
    uint256 public constant MIN_PAYMENT_INTERVAL = 1 seconds;
    
    // Analytics
    mapping(string => uint256) public totalCollectedByOperation;
    uint256 public totalFeesCollected;
    uint256 public totalPayments;

    // Constants
    uint256 public constant MAX_FEE_AMOUNT = 10 ether; // Maximum fee: 10 0G tokens
    uint256 public constant BASIS_POINTS = 10000; // 100% = 10000 basis points
    uint256 public constant MIN_PAYMENT_AMOUNT = 1000; // Minimum payment: 0.000000000000001 0G

    // =============================================================================
    // EVENTS
    // =============================================================================

    event PaymentProcessed(
        address indexed payer,
        string indexed operation,
        uint256 amount,
        uint256 agentId,
        string pluginId,
        uint256 indexed paymentId
    );

    event FeeUpdated(
        string indexed operation,
        uint256 oldAmount,
        uint256 newAmount,
        bool enabled
    );

    event FeeToggled(
        string indexed operation,
        bool enabled
    );

    event RevenueDistributed(
        uint256 agentId,
        address indexed creator,
        address indexed pluginDev,
        uint256 creatorAmount,
        uint256 pluginDevAmount,
        uint256 platformAmount
    );

    event EmergencyFeeToggled(bool disabled);

    event PlatformTreasuryUpdated(
        address indexed oldTreasury,
        address indexed newTreasury
    );

    event RevenueShareUpdated(
        uint256 platformShare,
        uint256 creatorShare,
        uint256 pluginDevShare
    );

    event EarningsWithdrawn(
        address indexed recipient,
        uint256 amount,
        string recipientType
    );

    // =============================================================================
    // MODIFIERS
    // =============================================================================

    modifier validOperation(string calldata operation) {
        require(fees[operation].amount > 0 || bytes(operation).length > 0, "Invalid operation");
        _;
    }

    modifier feesEnabled() {
        require(!emergencyFeeDisabled, "Fees temporarily disabled");
        _;
    }

    modifier rateLimited() {
        require(
            block.timestamp >= lastPaymentTime[msg.sender] + MIN_PAYMENT_INTERVAL,
            "Rate limited: too many payments"
        );
        lastPaymentTime[msg.sender] = block.timestamp;
        _;
    }

    modifier validFeeAmount(uint256 amount) {
        require(amount >= MIN_PAYMENT_AMOUNT && amount <= MAX_FEE_AMOUNT, "Invalid fee amount");
        _;
    }

    // =============================================================================
    // INITIALIZER
    // =============================================================================

    function initialize(
        address initialOwner,
        address _platformTreasury
    ) public initializer {
        __Ownable_init(initialOwner);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        
        platformTreasury = _platformTreasury;
        emergencyFeeDisabled = false;
        
        // Default revenue share: 60% platform, 25% creator, 15% plugin dev
        revenueShare = RevenueShare({
            platformShare: 6000,
            creatorShare: 2500,
            pluginDevShare: 1500
        });

        // Initialize default fee operations
        _initializeDefaultFees();
    }

    // =============================================================================
    // PAYMENT FUNCTIONS
    // =============================================================================

    /**
     * @dev Process payment for agent creation
     * @param agentId The agent ID being created
     * @return paymentId The payment record ID
     */
    function payForAgentCreation(
        uint256 agentId
    ) external payable nonReentrant whenNotPaused feesEnabled rateLimited returns (uint256) {
        return _processPayment("agent_creation", agentId, "");
    }

    /**
     * @dev Process payment for making agent public
     * @param agentId The agent ID being made public
     * @return paymentId The payment record ID
     */
    function payForMakePublic(
        uint256 agentId
    ) external payable nonReentrant whenNotPaused feesEnabled returns (uint256) {
        return _processPayment("agent_public", agentId, "");
    }

    /**
     * @dev Process payment for agent updates
     * @param agentId The agent ID being updated
     * @return paymentId The payment record ID
     */
    function payForAgentUpdate(
        uint256 agentId
    ) external payable nonReentrant whenNotPaused feesEnabled returns (uint256) {
        return _processPayment("agent_update", agentId, "");
    }

    /**
     * @dev Process payment for enabling a plugin
     * @param agentId The agent ID
     * @param pluginId The plugin being enabled
     * @return paymentId The payment record ID
     */
    function payForPluginEnable(
        uint256 agentId,
        string calldata pluginId
    ) external payable nonReentrant whenNotPaused feesEnabled returns (uint256) {
        return _processPayment("plugin_enable", agentId, pluginId);
    }

    /**
     * @dev Process payment for privacy toggle
     * @param agentId The agent ID
     * @return paymentId The payment record ID
     */
    function payForPrivacyToggle(
        uint256 agentId
    ) external payable nonReentrant whenNotPaused feesEnabled returns (uint256) {
        return _processPayment("privacy_toggle", agentId, "");
    }

    /**
     * @dev Process payment for agent transfer
     * @param agentId The agent ID being transferred
     * @return paymentId The payment record ID
     */
    function payForAgentTransfer(
        uint256 agentId
    ) external payable nonReentrant whenNotPaused feesEnabled returns (uint256) {
        return _processPayment("agent_transfer", agentId, "");
    }

    /**
     * @dev Generic payment processing for custom operations
     * @param operation The operation type
     * @param agentId Related agent ID (0 if not applicable)
     * @param pluginId Related plugin ID (empty if not applicable)
     * @return paymentId The payment record ID
     */
    function processCustomPayment(
        string calldata operation,
        uint256 agentId,
        string calldata pluginId
    ) external payable nonReentrant whenNotPaused feesEnabled validOperation(operation) returns (uint256) {
        return _processPayment(operation, agentId, pluginId);
    }

    // =============================================================================
    // FEE MANAGEMENT
    // =============================================================================

    /**
     * @dev Update fee for an operation
     * @param operation The operation to update
     * @param newAmount New fee amount in wei
     * @param enabled Whether the fee is enabled
     */
    function updateFee(
        string calldata operation,
        uint256 newAmount,
        bool enabled
    ) external onlyOwner validFeeAmount(newAmount) {
        uint256 oldAmount = fees[operation].amount;
        
        fees[operation].amount = newAmount;
        fees[operation].enabled = enabled;
        fees[operation].lastUpdated = block.timestamp;

        // Add to operations list if new
        if (oldAmount == 0) {
            feeOperations.push(operation);
        }

        emit FeeUpdated(operation, oldAmount, newAmount, enabled);
    }

    /**
     * @dev Toggle fee enabled/disabled status
     * @param operation The operation to toggle
     * @param enabled New enabled status
     */
    function toggleFee(
        string calldata operation,
        bool enabled
    ) external onlyOwner validOperation(operation) {
        fees[operation].enabled = enabled;
        fees[operation].lastUpdated = block.timestamp;

        emit FeeToggled(operation, enabled);
    }

    /**
     * @dev Emergency disable all fees
     * @param disabled Whether to disable all fees
     */
    function setEmergencyFeeDisabled(bool disabled) external onlyOwner {
        emergencyFeeDisabled = disabled;
        emit EmergencyFeeToggled(disabled);
    }

    /**
     * @dev Update platform treasury address
     * @param newTreasury New treasury address
     */
    function updatePlatformTreasury(address newTreasury) external onlyOwner {
        require(newTreasury != address(0), "Invalid treasury address");
        address oldTreasury = platformTreasury;
        platformTreasury = newTreasury;
        emit PlatformTreasuryUpdated(oldTreasury, newTreasury);
    }

    /**
     * @dev Update revenue sharing percentages
     * @param _platformShare Platform share in basis points
     * @param _creatorShare Creator share in basis points  
     * @param _pluginDevShare Plugin developer share in basis points
     */
    function updateRevenueShare(
        uint256 _platformShare,
        uint256 _creatorShare,
        uint256 _pluginDevShare
    ) external onlyOwner {
        require(_platformShare + _creatorShare + _pluginDevShare == BASIS_POINTS, "Shares must sum to 100%");
        
        revenueShare.platformShare = _platformShare;
        revenueShare.creatorShare = _creatorShare;
        revenueShare.pluginDevShare = _pluginDevShare;

        emit RevenueShareUpdated(_platformShare, _creatorShare, _pluginDevShare);
    }

    // =============================================================================
    // REVENUE DISTRIBUTION
    // =============================================================================

    /**
     * @dev Distribute revenue for agent-related payment
     * @param agentId The agent ID
     * @param creator Creator address
     * @param pluginDev Plugin developer address (address(0) if not applicable)
     * @param totalAmount Total amount to distribute
     */
    function distributeRevenue(
        uint256 agentId,
        address creator,
        address pluginDev,
        uint256 totalAmount
    ) external onlyOwner {
        require(creator != address(0), "Invalid creator address");
        require(totalAmount > 0, "Invalid amount");

        uint256 creatorAmount = (totalAmount * revenueShare.creatorShare) / BASIS_POINTS;
        uint256 pluginDevAmount = 0;
        
        if (pluginDev != address(0)) {
            pluginDevAmount = (totalAmount * revenueShare.pluginDevShare) / BASIS_POINTS;
            pluginDevEarnings[pluginDev] += pluginDevAmount;
        }

        uint256 platformAmount = totalAmount - creatorAmount - pluginDevAmount;

        creatorEarnings[creator] += creatorAmount;
        platformEarnings += platformAmount;

        emit RevenueDistributed(agentId, creator, pluginDev, creatorAmount, pluginDevAmount, platformAmount);
    }

    /**
     * @dev Withdraw creator earnings
     */
    function withdrawCreatorEarnings() external nonReentrant {
        uint256 amount = creatorEarnings[msg.sender];
        require(amount > 0, "No earnings to withdraw");

        creatorEarnings[msg.sender] = 0;
        
        (bool success, ) = payable(msg.sender).call{value: amount}("");
        require(success, "Transfer failed");

        emit EarningsWithdrawn(msg.sender, amount, "creator");
    }

    /**
     * @dev Withdraw plugin developer earnings
     */
    function withdrawPluginDevEarnings() external nonReentrant {
        uint256 amount = pluginDevEarnings[msg.sender];
        require(amount > 0, "No earnings to withdraw");

        pluginDevEarnings[msg.sender] = 0;
        
        (bool success, ) = payable(msg.sender).call{value: amount}("");
        require(success, "Transfer failed");

        emit EarningsWithdrawn(msg.sender, amount, "plugin_dev");
    }

    /**
     * @dev Withdraw platform earnings (owner only)
     */
    function withdrawPlatformEarnings() external onlyOwner nonReentrant {
        uint256 amount = platformEarnings;
        require(amount > 0, "No earnings to withdraw");

        platformEarnings = 0;
        
        (bool success, ) = payable(platformTreasury).call{value: amount}("");
        require(success, "Transfer failed");

        emit EarningsWithdrawn(platformTreasury, amount, "platform");
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @dev Get fee for an operation
     */
    function getFee(string calldata operation) external view returns (FeeStructure memory) {
        return fees[operation];
    }

    /**
     * @dev Get effective fee amount (0 if disabled or emergency disabled)
     */
    function getEffectiveFee(string calldata operation) external view returns (uint256) {
        if (emergencyFeeDisabled || !fees[operation].enabled) {
            return 0;
        }
        return fees[operation].amount;
    }

    /**
     * @dev Get all fee operations
     */
    function getFeeOperations() external view returns (string[] memory) {
        return feeOperations;
    }

    /**
     * @dev Get payment record
     */
    function getPaymentRecord(uint256 paymentId) external view returns (PaymentRecord memory) {
        require(paymentId < paymentHistory.length, "Invalid payment ID");
        return paymentHistory[paymentId];
    }

    /**
     * @dev Get user payment history
     */
    function getUserPayments(address user) external view returns (uint256[] memory) {
        return userPayments[user];
    }

    /**
     * @dev Get agent payment history
     */
    function getAgentPayments(uint256 agentId) external view returns (uint256[] memory) {
        return agentPayments[agentId];
    }

    /**
     * @dev Get platform statistics
     */
    function getPlatformStats() external view returns (
        uint256 totalFees,
        uint256 totalPaymentCount,
        uint256 platformEarningsAmount,
        bool emergencyDisabled
    ) {
        return (
            totalFeesCollected,
            totalPayments,
            platformEarnings,
            emergencyFeeDisabled
        );
    }

    /**
     * @dev Get user earnings (creator and plugin dev)
     */
    function getUserEarnings(address user) external view returns (uint256 creatorAmount, uint256 pluginDevAmount) {
        return (creatorEarnings[user], pluginDevEarnings[user]);
    }

    // =============================================================================
    // INTERNAL FUNCTIONS
    // =============================================================================

    function _processPayment(
        string memory operation,
        uint256 agentId,
        string memory pluginId
    ) internal returns (uint256) {
        FeeStructure memory feeInfo = fees[operation];
        uint256 requiredAmount = emergencyFeeDisabled ? 0 : (feeInfo.enabled ? feeInfo.amount : 0);
        
        require(msg.value >= requiredAmount, "Insufficient payment");

        // Refund excess payment
        if (msg.value > requiredAmount) {
            uint256 refund = msg.value - requiredAmount;
            (bool success, ) = payable(msg.sender).call{value: refund}("");
            require(success, "Refund failed");
        }

        // Record payment
        uint256 paymentId = paymentHistory.length;
        paymentHistory.push(PaymentRecord({
            payer: msg.sender,
            operation: operation,
            amount: requiredAmount,
            timestamp: block.timestamp,
            agentId: agentId,
            pluginId: pluginId
        }));

        // Update tracking
        userPayments[msg.sender].push(paymentId);
        if (agentId > 0) {
            agentPayments[agentId].push(paymentId);
        }

        // Update analytics
        totalCollectedByOperation[operation] += requiredAmount;
        totalFeesCollected += requiredAmount;
        totalPayments++;

        emit PaymentProcessed(msg.sender, operation, requiredAmount, agentId, pluginId, paymentId);

        return paymentId;
    }

    function _initializeDefaultFees() internal {
        // Agent creation: 0.02 0G
        fees["agent_creation"] = FeeStructure({
            amount: 0.02 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("agent_creation");

        // Make public: 0.015 0G
        fees["agent_public"] = FeeStructure({
            amount: 0.015 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("agent_public");

        // Agent update: 0.005 0G
        fees["agent_update"] = FeeStructure({
            amount: 0.005 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("agent_update");

        // Plugin enable: 0.01 0G
        fees["plugin_enable"] = FeeStructure({
            amount: 0.01 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("plugin_enable");

        // Privacy toggle: 0.01 0G
        fees["privacy_toggle"] = FeeStructure({
            amount: 0.01 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("privacy_toggle");

        // Agent transfer: 0.02 0G
        fees["agent_transfer"] = FeeStructure({
            amount: 0.02 ether,
            enabled: true,
            lastUpdated: block.timestamp,
            recipient: address(0)
        });
        feeOperations.push("agent_transfer");
    }

    // =============================================================================
    // ADMIN FUNCTIONS
    // =============================================================================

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
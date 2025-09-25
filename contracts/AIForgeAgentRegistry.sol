// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title AIForgeAgentRegistry
 * @dev Core registry contract for AI Forge agents on 0G Chain
 * @notice This contract manages agent ownership, metadata, and public visibility
 * 
 * Key Features:
 * - Upgradeable via UUPS proxy pattern
 * - Agent ownership management
 * - 0G Storage integration for decentralized metadata
 * - Public/private agent visibility control
 * - Agent versioning and updates
 * - Emergency pause functionality
 */
contract AIForgeAgentRegistry is 
    Initializable, 
    OwnableUpgradeable, 
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable
{
    // =============================================================================
    // STRUCTS & ENUMS
    // =============================================================================

    struct Agent {
        address owner;              // Agent creator/owner
        string name;               // Agent display name
        string storageHash;        // 0G Storage hash for full metadata
        bool isPublic;            // Marketplace visibility
        uint256 createdAt;        // Creation timestamp
        uint256 updatedAt;        // Last update timestamp
        uint256 version;          // Agent version number
        string[] enabledPlugins;  // List of enabled plugin identifiers
        uint256 totalRatings;     // Number of ratings received
        uint256 ratingSum;        // Sum of all ratings (for average calculation)
    }

    enum AgentStatus {
        Active,
        Paused,
        Deprecated
    }

    // =============================================================================
    // STATE VARIABLES
    // =============================================================================

    // Agent storage
    mapping(uint256 => Agent) public agents;
    mapping(uint256 => AgentStatus) public agentStatus;
    
    // Owner to agent IDs mapping
    mapping(address => uint256[]) public ownerAgents;
    
    // Public agent tracking
    uint256[] public publicAgentIds;
    mapping(uint256 => bool) public isPublicAgent;
    
    // Agent ID counter
    uint256 private _nextAgentId;
    
    // Maximum values for security
    uint256 public constant MAX_NAME_LENGTH = 100;
    uint256 public constant MAX_STORAGE_HASH_LENGTH = 100;
    uint256 public constant MAX_PLUGINS_PER_AGENT = 20;
    uint256 public constant MAX_AGENTS_PER_OWNER = 1000;

    // =============================================================================
    // EVENTS
    // =============================================================================

    event AgentRegistered(
        uint256 indexed agentId,
        address indexed owner,
        string name,
        string storageHash,
        bool isPublic
    );

    event AgentUpdated(
        uint256 indexed agentId,
        string newStorageHash,
        uint256 newVersion
    );

    event AgentPublicStatusChanged(
        uint256 indexed agentId,
        bool isPublic,
        address indexed owner
    );

    event AgentOwnershipTransferred(
        uint256 indexed agentId,
        address indexed previousOwner,
        address indexed newOwner
    );

    event AgentPluginEnabled(
        uint256 indexed agentId,
        string pluginId,
        address indexed owner
    );

    event AgentPluginDisabled(
        uint256 indexed agentId,
        string pluginId,
        address indexed owner
    );

    event AgentRated(
        uint256 indexed agentId,
        address indexed rater,
        uint256 rating
    );

    event AgentStatusChanged(
        uint256 indexed agentId,
        AgentStatus oldStatus,
        AgentStatus newStatus
    );

    // =============================================================================
    // MODIFIERS
    // =============================================================================

    modifier onlyAgentOwner(uint256 agentId) {
        require(agents[agentId].owner == msg.sender, "Not agent owner");
        _;
    }

    modifier agentExists(uint256 agentId) {
        require(agents[agentId].owner != address(0), "Agent does not exist");
        _;
    }

    modifier validAgentId(uint256 agentId) {
        require(agentId > 0 && agentId < _nextAgentId, "Invalid agent ID");
        _;
    }

    modifier validRating(uint256 rating) {
        require(rating >= 1 && rating <= 5, "Rating must be 1-5");
        _;
    }

    // =============================================================================
    // INITIALIZER
    // =============================================================================

    function initialize(address initialOwner) public initializer {
        __Ownable_init(initialOwner);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        
        _nextAgentId = 1; // Start agent IDs from 1
    }

    // =============================================================================
    // CORE FUNCTIONS
    // =============================================================================

    /**
     * @dev Register a new AI agent
     * @param name Agent display name
     * @param storageHash 0G Storage hash containing full agent metadata
     * @param isPublic Whether agent should be publicly visible
     * @return agentId The newly created agent ID
     */
    function registerAgent(
        string calldata name,
        string calldata storageHash,
        bool isPublic
    ) external nonReentrant whenNotPaused returns (uint256) {
        require(bytes(name).length > 0 && bytes(name).length <= MAX_NAME_LENGTH, "Invalid name length");
        require(bytes(storageHash).length > 0 && bytes(storageHash).length <= MAX_STORAGE_HASH_LENGTH, "Invalid storage hash");
        require(ownerAgents[msg.sender].length < MAX_AGENTS_PER_OWNER, "Too many agents");

        uint256 agentId = _nextAgentId++;
        
        agents[agentId] = Agent({
            owner: msg.sender,
            name: name,
            storageHash: storageHash,
            isPublic: isPublic,
            createdAt: block.timestamp,
            updatedAt: block.timestamp,
            version: 1,
            enabledPlugins: new string[](0),
            totalRatings: 0,
            ratingSum: 0
        });

        agentStatus[agentId] = AgentStatus.Active;
        ownerAgents[msg.sender].push(agentId);

        if (isPublic) {
            publicAgentIds.push(agentId);
            isPublicAgent[agentId] = true;
        }

        emit AgentRegistered(agentId, msg.sender, name, storageHash, isPublic);
        
        return agentId;
    }

    /**
     * @dev Update an existing agent's metadata
     * @param agentId Agent to update
     * @param newStorageHash New 0G Storage hash with updated metadata
     */
    function updateAgent(
        uint256 agentId,
        string calldata newStorageHash
    ) external onlyAgentOwner(agentId) agentExists(agentId) whenNotPaused {
        require(bytes(newStorageHash).length > 0 && bytes(newStorageHash).length <= MAX_STORAGE_HASH_LENGTH, "Invalid storage hash");
        require(agentStatus[agentId] == AgentStatus.Active, "Agent not active");

        agents[agentId].storageHash = newStorageHash;
        agents[agentId].updatedAt = block.timestamp;
        agents[agentId].version++;

        emit AgentUpdated(agentId, newStorageHash, agents[agentId].version);
    }

    /**
     * @dev Toggle agent public/private status
     * @param agentId Agent to update
     * @param isPublic New public status
     */
    function setAgentPublicStatus(
        uint256 agentId,
        bool isPublic
    ) external onlyAgentOwner(agentId) agentExists(agentId) whenNotPaused {
        require(agentStatus[agentId] == AgentStatus.Active, "Agent not active");
        
        Agent storage agent = agents[agentId];
        
        if (agent.isPublic != isPublic) {
            agent.isPublic = isPublic;
            agent.updatedAt = block.timestamp;

            if (isPublic && !isPublicAgent[agentId]) {
                // Make public
                publicAgentIds.push(agentId);
                isPublicAgent[agentId] = true;
            } else if (!isPublic && isPublicAgent[agentId]) {
                // Make private - remove from public list
                _removeFromPublicList(agentId);
                isPublicAgent[agentId] = false;
            }

            emit AgentPublicStatusChanged(agentId, isPublic, msg.sender);
        }
    }

    /**
     * @dev Transfer agent ownership to a new address
     * @param agentId Agent to transfer
     * @param newOwner New owner address
     */
    function transferAgentOwnership(
        uint256 agentId,
        address newOwner
    ) external onlyAgentOwner(agentId) agentExists(agentId) whenNotPaused {
        require(newOwner != address(0), "Invalid new owner");
        require(newOwner != agents[agentId].owner, "Already owner");
        require(ownerAgents[newOwner].length < MAX_AGENTS_PER_OWNER, "New owner has too many agents");

        address previousOwner = agents[agentId].owner;
        agents[agentId].owner = newOwner;
        agents[agentId].updatedAt = block.timestamp;

        // Update owner mappings
        _removeAgentFromOwner(agentId, previousOwner);
        ownerAgents[newOwner].push(agentId);

        emit AgentOwnershipTransferred(agentId, previousOwner, newOwner);
    }

    /**
     * @dev Enable a plugin for an agent
     * @param agentId Agent to update
     * @param pluginId Plugin identifier to enable
     */
    function enableAgentPlugin(
        uint256 agentId,
        string calldata pluginId
    ) external onlyAgentOwner(agentId) agentExists(agentId) whenNotPaused {
        require(bytes(pluginId).length > 0, "Invalid plugin ID");
        require(agents[agentId].enabledPlugins.length < MAX_PLUGINS_PER_AGENT, "Too many plugins");
        require(!_hasPlugin(agentId, pluginId), "Plugin already enabled");

        agents[agentId].enabledPlugins.push(pluginId);
        agents[agentId].updatedAt = block.timestamp;

        emit AgentPluginEnabled(agentId, pluginId, msg.sender);
    }

    /**
     * @dev Disable a plugin for an agent
     * @param agentId Agent to update
     * @param pluginId Plugin identifier to disable
     */
    function disableAgentPlugin(
        uint256 agentId,
        string calldata pluginId
    ) external onlyAgentOwner(agentId) agentExists(agentId) whenNotPaused {
        require(_hasPlugin(agentId, pluginId), "Plugin not enabled");

        _removePlugin(agentId, pluginId);
        agents[agentId].updatedAt = block.timestamp;

        emit AgentPluginDisabled(agentId, pluginId, msg.sender);
    }

    /**
     * @dev Rate an agent (1-5 stars)
     * @param agentId Agent to rate
     * @param rating Rating value (1-5)
     */
    function rateAgent(
        uint256 agentId,
        uint256 rating
    ) external agentExists(agentId) validRating(rating) whenNotPaused {
        require(agents[agentId].isPublic, "Can only rate public agents");
        require(agents[agentId].owner != msg.sender, "Cannot rate own agent");

        agents[agentId].totalRatings++;
        agents[agentId].ratingSum += rating;

        emit AgentRated(agentId, msg.sender, rating);
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @dev Get agent details
     */
    function getAgent(uint256 agentId) external view agentExists(agentId) returns (Agent memory) {
        return agents[agentId];
    }

    /**
     * @dev Get agent average rating
     */
    function getAgentAverageRating(uint256 agentId) external view agentExists(agentId) returns (uint256) {
        if (agents[agentId].totalRatings == 0) return 0;
        return agents[agentId].ratingSum / agents[agentId].totalRatings;
    }

    /**
     * @dev Get all agents owned by an address
     */
    function getAgentsByOwner(address owner) external view returns (uint256[] memory) {
        return ownerAgents[owner];
    }

    /**
     * @dev Get all public agent IDs
     */
    function getPublicAgents() external view returns (uint256[] memory) {
        return publicAgentIds;
    }

    /**
     * @dev Get paginated public agents
     */
    function getPublicAgentsPaginated(
        uint256 offset,
        uint256 limit
    ) external view returns (uint256[] memory, uint256) {
        require(limit > 0 && limit <= 100, "Invalid limit");
        
        uint256 totalPublic = publicAgentIds.length;
        if (offset >= totalPublic) {
            return (new uint256[](0), totalPublic);
        }

        uint256 end = offset + limit;
        if (end > totalPublic) {
            end = totalPublic;
        }

        uint256[] memory result = new uint256[](end - offset);
        for (uint256 i = offset; i < end; i++) {
            result[i - offset] = publicAgentIds[i];
        }

        return (result, totalPublic);
    }

    /**
     * @dev Check if agent has a specific plugin enabled
     */
    function hasPlugin(uint256 agentId, string calldata pluginId) external view agentExists(agentId) returns (bool) {
        return _hasPlugin(agentId, pluginId);
    }

    /**
     * @dev Get next agent ID
     */
    function getNextAgentId() external view returns (uint256) {
        return _nextAgentId;
    }

    /**
     * @dev Get total number of agents
     */
    function getTotalAgents() external view returns (uint256) {
        return _nextAgentId - 1;
    }

    /**
     * @dev Get total number of public agents
     */
    function getTotalPublicAgents() external view returns (uint256) {
        return publicAgentIds.length;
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

    /**
     * @dev Set agent status (admin only)
     */
    function setAgentStatus(
        uint256 agentId,
        AgentStatus newStatus
    ) external onlyOwner agentExists(agentId) {
        AgentStatus oldStatus = agentStatus[agentId];
        agentStatus[agentId] = newStatus;

        emit AgentStatusChanged(agentId, oldStatus, newStatus);
    }

    // =============================================================================
    // INTERNAL FUNCTIONS
    // =============================================================================

    function _hasPlugin(uint256 agentId, string calldata pluginId) internal view returns (bool) {
        string[] memory plugins = agents[agentId].enabledPlugins;
        for (uint256 i = 0; i < plugins.length; i++) {
            if (keccak256(abi.encodePacked(plugins[i])) == keccak256(abi.encodePacked(pluginId))) {
                return true;
            }
        }
        return false;
    }

    function _removePlugin(uint256 agentId, string calldata pluginId) internal {
        string[] storage plugins = agents[agentId].enabledPlugins;
        for (uint256 i = 0; i < plugins.length; i++) {
            if (keccak256(abi.encodePacked(plugins[i])) == keccak256(abi.encodePacked(pluginId))) {
                plugins[i] = plugins[plugins.length - 1];
                plugins.pop();
                break;
            }
        }
    }

    function _removeFromPublicList(uint256 agentId) internal {
        for (uint256 i = 0; i < publicAgentIds.length; i++) {
            if (publicAgentIds[i] == agentId) {
                publicAgentIds[i] = publicAgentIds[publicAgentIds.length - 1];
                publicAgentIds.pop();
                break;
            }
        }
    }

    function _removeAgentFromOwner(uint256 agentId, address owner) internal {
        uint256[] storage ownerAgentList = ownerAgents[owner];
        for (uint256 i = 0; i < ownerAgentList.length; i++) {
            if (ownerAgentList[i] == agentId) {
                ownerAgentList[i] = ownerAgentList[ownerAgentList.length - 1];
                ownerAgentList.pop();
                break;
            }
        }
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
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title FramedPaymentSplitter
/// @notice Handles dynamic payment splits for FRAMED content subscriptions
/// @dev Supports artist, platform, referrer, and collaborator splits
contract FramedPaymentSplitter is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============ Constants ============

    /// @notice Basis points denominator (100% = 10000)
    uint256 public constant BASIS_POINTS = 10000;

    /// @notice Maximum artist share (90%)
    uint256 public constant MAX_ARTIST_SHARE = 9000;

    /// @notice Minimum artist share (50%)
    uint256 public constant MIN_ARTIST_SHARE = 5000;

    /// @notice Minimum platform share (10%)
    uint256 public constant MIN_PLATFORM_SHARE = 1000;

    /// @notice Maximum referrer share (10%)
    uint256 public constant MAX_REFERRER_SHARE = 1000;

    // ============ Types ============

    struct SplitConfig {
        address[] recipients;
        uint256[] shares; // in basis points
        bool locked;
    }

    struct Recipient {
        address addr;
        uint256 share; // in basis points
    }

    // ============ Storage ============

    /// @notice The payment token (USDC on Base)
    IERC20 public immutable USDC;

    /// @notice The platform address that receives platform fees
    address public platformAddress;

    /// @notice Global default split configuration
    SplitConfig public globalDefault;

    /// @notice Artist-specific default split configurations
    mapping(address => SplitConfig) public artistDefaults;

    /// @notice Content-specific split configurations
    mapping(uint256 => SplitConfig) public contentSplits;

    /// @notice Content ID to artist address mapping
    mapping(uint256 => address) public contentArtist;

    /// @notice Authorized callers (e.g., SubscriptionNFT contract)
    mapping(address => bool) public authorizedCallers;

    // ============ Events ============

    event PaymentDistributed(uint256 indexed contentId, uint256 amount, address indexed referrer);
    event GlobalDefaultSet(address[] recipients, uint256[] shares);
    event ArtistDefaultSet(address indexed artist, address[] recipients, uint256[] shares);
    event ContentSplitSet(uint256 indexed contentId, address[] recipients, uint256[] shares);
    event ContentSplitLocked(uint256 indexed contentId);
    event ContentArtistSet(uint256 indexed contentId, address indexed artist);
    event PlatformAddressUpdated(address indexed oldAddress, address indexed newAddress);
    event CallerAuthorized(address indexed caller, bool authorized);

    // ============ Errors ============

    error InvalidRecipient();
    error InvalidShares();
    error SharesSumInvalid();
    error SplitLocked();
    error UnauthorizedCaller();
    error ContentNotConfigured();
    error InvalidPlatformShare();
    error InvalidArtistShare();
    error InvalidReferrerShare();

    // ============ Constructor ============

    /// @notice Creates a new FramedPaymentSplitter contract
    /// @param _usdc The address of the USDC token
    /// @param _platformAddress The address to receive platform fees
    constructor(address _usdc, address _platformAddress) Ownable(msg.sender) {
        if (_usdc == address(0) || _platformAddress == address(0)) revert InvalidRecipient();

        USDC = IERC20(_usdc);
        platformAddress = _platformAddress;

        // Set global default: 85% artist placeholder, 10% platform, 5% referrer placeholder
        // Artist address is resolved at distribution time
    }

    // ============ External Functions ============

    /// @notice Distributes payment according to the effective split configuration
    /// @param contentId The content ID for which payment is being made
    /// @param amount The total payment amount
    /// @param referrer The referrer address (if any)
    function distribute(uint256 contentId, uint256 amount, address referrer) external nonReentrant {
        if (!authorizedCallers[msg.sender] && msg.sender != owner()) revert UnauthorizedCaller();

        address artist = contentArtist[contentId];
        if (artist == address(0)) revert ContentNotConfigured();

        // Get effective split configuration
        (address[] memory recipients, uint256[] memory shares) = getEffectiveSplit(contentId, referrer);

        // Distribute payments
        uint256 remaining = amount;
        for (uint256 i = 0; i < recipients.length; i++) {
            uint256 share = (amount * shares[i]) / BASIS_POINTS;
            if (i == recipients.length - 1) {
                // Last recipient gets remaining to handle rounding
                share = remaining;
            }
            if (share > 0 && recipients[i] != address(0)) {
                USDC.safeTransfer(recipients[i], share);
                remaining -= share;
            }
        }

        emit PaymentDistributed(contentId, amount, referrer);
    }

    /// @notice Sets the content split configuration
    /// @param contentId The content ID to configure
    /// @param recipients Array of recipient addresses
    /// @param shares Array of shares in basis points
    function setContentSplit(uint256 contentId, address[] calldata recipients, uint256[] calldata shares) external {
        address artist = contentArtist[contentId];
        if (msg.sender != artist && msg.sender != owner()) revert UnauthorizedCaller();
        if (contentSplits[contentId].locked) revert SplitLocked();

        _validateAndSetSplit(contentId, recipients, shares, false);
        emit ContentSplitSet(contentId, recipients, shares);
    }

    /// @notice Locks a content split configuration permanently
    /// @param contentId The content ID to lock
    function lockContentSplit(uint256 contentId) external {
        address artist = contentArtist[contentId];
        if (msg.sender != artist && msg.sender != owner()) revert UnauthorizedCaller();

        contentSplits[contentId].locked = true;
        emit ContentSplitLocked(contentId);
    }

    /// @notice Sets the artist default split configuration
    /// @param recipients Array of recipient addresses
    /// @param shares Array of shares in basis points
    function setArtistDefault(address[] calldata recipients, uint256[] calldata shares) external {
        _validateSplitConfig(recipients, shares);

        artistDefaults[msg.sender].recipients = recipients;
        artistDefaults[msg.sender].shares = shares;

        emit ArtistDefaultSet(msg.sender, recipients, shares);
    }

    /// @notice Gets the effective split configuration for a content piece
    /// @param contentId The content ID to get split for
    /// @param referrer The referrer address (if any)
    /// @return recipients Array of recipient addresses
    /// @return shares Array of shares in basis points
    function getEffectiveSplit(uint256 contentId, address referrer)
        public
        view
        returns (address[] memory recipients, uint256[] memory shares)
    {
        address artist = contentArtist[contentId];

        // Priority: content-specific > artist default > global default
        SplitConfig storage config;

        if (contentSplits[contentId].recipients.length > 0) {
            config = contentSplits[contentId];
        } else if (artistDefaults[artist].recipients.length > 0) {
            config = artistDefaults[artist];
        } else {
            // Use default split: artist 85%, platform 10%, referrer 5%
            return _getDefaultSplit(artist, referrer);
        }

        // Apply stored config, replacing referrer placeholder if needed
        return _applySplitConfig(config, artist, referrer);
    }

    // ============ Admin Functions ============

    /// @notice Sets the global default split configuration
    /// @param recipients Array of recipient addresses
    /// @param shares Array of shares in basis points
    function setGlobalDefault(address[] calldata recipients, uint256[] calldata shares) external onlyOwner {
        _validateSplitConfig(recipients, shares);

        globalDefault.recipients = recipients;
        globalDefault.shares = shares;

        emit GlobalDefaultSet(recipients, shares);
    }

    /// @notice Registers a content piece with its artist
    /// @param contentId The content ID to register
    /// @param artist The artist address
    function setContentArtist(uint256 contentId, address artist) external onlyOwner {
        if (artist == address(0)) revert InvalidRecipient();
        contentArtist[contentId] = artist;
        emit ContentArtistSet(contentId, artist);
    }

    /// @notice Registers multiple content pieces with their artists
    /// @param contentIds Array of content IDs
    /// @param artists Array of artist addresses
    function setContentArtists(uint256[] calldata contentIds, address[] calldata artists) external onlyOwner {
        require(contentIds.length == artists.length, "Length mismatch");
        for (uint256 i = 0; i < contentIds.length; i++) {
            if (artists[i] == address(0)) revert InvalidRecipient();
            contentArtist[contentIds[i]] = artists[i];
            emit ContentArtistSet(contentIds[i], artists[i]);
        }
    }

    /// @notice Updates the platform address
    /// @param newPlatformAddress The new platform address
    function setPlatformAddress(address newPlatformAddress) external onlyOwner {
        if (newPlatformAddress == address(0)) revert InvalidRecipient();
        address oldAddress = platformAddress;
        platformAddress = newPlatformAddress;
        emit PlatformAddressUpdated(oldAddress, newPlatformAddress);
    }

    /// @notice Authorizes or deauthorizes a caller
    /// @param caller The caller address
    /// @param authorized Whether the caller is authorized
    function setAuthorizedCaller(address caller, bool authorized) external onlyOwner {
        authorizedCallers[caller] = authorized;
        emit CallerAuthorized(caller, authorized);
    }

    /// @notice Emergency withdraw function for stuck tokens
    /// @param token The token address to withdraw
    /// @param to The address to send tokens to
    /// @param amount The amount to withdraw
    function emergencyWithdraw(address token, address to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert InvalidRecipient();
        IERC20(token).safeTransfer(to, amount);
    }

    // ============ Internal Functions ============

    function _getDefaultSplit(address artist, address referrer)
        internal
        view
        returns (address[] memory recipients, uint256[] memory shares)
    {
        if (referrer != address(0)) {
            recipients = new address[](3);
            shares = new uint256[](3);
            recipients[0] = artist;
            recipients[1] = platformAddress;
            recipients[2] = referrer;
            shares[0] = 8500; // 85%
            shares[1] = 1000; // 10%
            shares[2] = 500; // 5%
        } else {
            recipients = new address[](2);
            shares = new uint256[](2);
            recipients[0] = artist;
            recipients[1] = platformAddress;
            shares[0] = 9000; // 90%
            shares[1] = 1000; // 10%
        }
    }

    function _applySplitConfig(SplitConfig storage config, address artist, address referrer)
        internal
        view
        returns (address[] memory recipients, uint256[] memory shares)
    {
        uint256 len = config.recipients.length;
        recipients = new address[](len);
        shares = new uint256[](len);

        for (uint256 i = 0; i < len; i++) {
            recipients[i] = config.recipients[i];
            shares[i] = config.shares[i];

            // Replace placeholder addresses
            if (recipients[i] == address(1)) {
                // Artist placeholder
                recipients[i] = artist;
            } else if (recipients[i] == address(2)) {
                // Platform placeholder
                recipients[i] = platformAddress;
            } else if (recipients[i] == address(3)) {
                // Referrer placeholder
                recipients[i] = referrer != address(0) ? referrer : artist;
                // If no referrer, artist gets the referrer share
            }
        }
    }

    function _validateAndSetSplit(
        uint256 contentId,
        address[] calldata recipients,
        uint256[] calldata shares,
        bool isGlobal
    ) internal {
        _validateSplitConfig(recipients, shares);

        contentSplits[contentId].recipients = recipients;
        contentSplits[contentId].shares = shares;
    }

    function _validateSplitConfig(address[] calldata recipients, uint256[] calldata shares) internal pure {
        if (recipients.length != shares.length) revert InvalidShares();
        if (recipients.length == 0) revert InvalidRecipient();

        uint256 totalShares = 0;
        for (uint256 i = 0; i < shares.length; i++) {
            totalShares += shares[i];
        }

        if (totalShares != BASIS_POINTS) revert SharesSumInvalid();
    }
}

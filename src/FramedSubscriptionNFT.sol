// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721Enumerable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./interfaces/IERC5643.sol";

/// @title FramedSubscriptionNFT
/// @notice EIP-5643 compliant subscription NFT for FRAMED content access
/// @dev Each NFT represents a subscription to a specific content piece
contract FramedSubscriptionNFT is ERC721, ERC721Enumerable, IERC5643, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============ Storage ============

    /// @notice The payment token (USDC on Base)
    IERC20 public immutable paymentToken;

    /// @notice The payment splitter contract that receives payments
    address public paymentSplitter;

    /// @notice Counter for token IDs
    uint256 private _nextTokenId;

    /// @notice Subscription expiration timestamps
    mapping(uint256 => uint64) private _expirations;

    /// @notice Whether a subscription is renewable
    mapping(uint256 => bool) private _renewable;

    /// @notice Content ID associated with each token
    mapping(uint256 => uint256) public tokenContentId;

    /// @notice Price per duration unit (30 days) for each content ID
    mapping(uint256 => uint256) public contentPrice;

    /// @notice Duration unit in seconds (default: 30 days)
    uint64 public constant DURATION_UNIT = 30 days;

    /// @notice Minimum subscription duration (1 unit = 30 days)
    uint64 public constant MIN_DURATION = 1;

    /// @notice Maximum subscription duration (12 units = 360 days)
    uint64 public constant MAX_DURATION = 12;

    /// @notice Base URI for token metadata
    string private _baseTokenURI;

    // ============ Events ============

    event ContentPriceSet(uint256 indexed contentId, uint256 price);
    event PaymentSplitterUpdated(address indexed oldSplitter, address indexed newSplitter);
    event SubscriptionMinted(
        uint256 indexed tokenId, address indexed subscriber, uint256 indexed contentId, uint64 expiration
    );

    // ============ Errors ============

    error InvalidContentId();
    error InvalidDuration();
    error ContentNotConfigured();
    error InsufficientPayment();
    error NotTokenOwner();
    error SubscriptionNotRenewable();
    error SubscriptionStillActive();
    error InvalidPaymentSplitter();
    error TransferFailed();

    // ============ Constructor ============

    /// @notice Creates a new FramedSubscriptionNFT contract
    /// @param _paymentToken The address of the payment token (USDC)
    /// @param _paymentSplitter The address of the payment splitter contract
    constructor(address _paymentToken, address _paymentSplitter)
        ERC721("FRAMED Subscription", "FRAMED")
        Ownable(msg.sender)
    {
        if (_paymentToken == address(0)) revert InvalidPaymentSplitter();
        if (_paymentSplitter == address(0)) revert InvalidPaymentSplitter();

        paymentToken = IERC20(_paymentToken);
        paymentSplitter = _paymentSplitter;
    }

    // ============ External Functions ============

    /// @notice Mints a new subscription NFT
    /// @param contentId The content ID to subscribe to
    /// @param durationUnits Number of 30-day units for the subscription
    /// @param referrer Optional referrer address for revenue split
    /// @return tokenId The minted token ID
    function mint(uint256 contentId, uint64 durationUnits, address referrer)
        external
        nonReentrant
        returns (uint256 tokenId)
    {
        if (contentId == 0) revert InvalidContentId();
        if (durationUnits < MIN_DURATION || durationUnits > MAX_DURATION) revert InvalidDuration();

        uint256 price = contentPrice[contentId];
        if (price == 0) revert ContentNotConfigured();

        uint256 totalCost = price * durationUnits;

        // Transfer payment to splitter
        paymentToken.safeTransferFrom(msg.sender, paymentSplitter, totalCost);

        // Call distribute on the payment splitter
        (bool success,) = paymentSplitter.call(
            abi.encodeWithSignature("distribute(uint256,uint256,address)", contentId, totalCost, referrer)
        );
        if (!success) revert TransferFailed();

        // Mint the subscription NFT
        tokenId = _nextTokenId++;
        _safeMint(msg.sender, tokenId);

        // Set subscription data
        uint64 expiration = uint64(block.timestamp) + (durationUnits * DURATION_UNIT);
        _expirations[tokenId] = expiration;
        _renewable[tokenId] = true;
        tokenContentId[tokenId] = contentId;

        emit SubscriptionMinted(tokenId, msg.sender, contentId, expiration);
        emit SubscriptionUpdate(tokenId, expiration);
    }

    /// @inheritdoc IERC5643
    function renewSubscription(uint256 tokenId, uint64 duration) external payable override nonReentrant {
        _requireOwned(tokenId);
        if (!_renewable[tokenId]) revert SubscriptionNotRenewable();

        uint64 durationUnits = duration / DURATION_UNIT;
        if (durationUnits < MIN_DURATION || durationUnits > MAX_DURATION) revert InvalidDuration();

        uint256 contentId = tokenContentId[tokenId];
        uint256 price = contentPrice[contentId];
        uint256 totalCost = price * durationUnits;

        // Transfer payment to splitter
        paymentToken.safeTransferFrom(msg.sender, paymentSplitter, totalCost);

        // Call distribute on the payment splitter (no referrer for renewals)
        (bool success,) = paymentSplitter.call(
            abi.encodeWithSignature("distribute(uint256,uint256,address)", contentId, totalCost, address(0))
        );
        if (!success) revert TransferFailed();

        // Extend subscription
        uint64 currentExpiration = _expirations[tokenId];
        uint64 startTime = currentExpiration > block.timestamp ? currentExpiration : uint64(block.timestamp);
        uint64 newExpiration = startTime + (durationUnits * DURATION_UNIT);
        _expirations[tokenId] = newExpiration;

        emit SubscriptionUpdate(tokenId, newExpiration);
    }

    /// @inheritdoc IERC5643
    function cancelSubscription(uint256 tokenId) external payable override {
        if (ownerOf(tokenId) != msg.sender) revert NotTokenOwner();

        _renewable[tokenId] = false;
        // Note: Subscription continues until expiration, just cannot be renewed

        emit SubscriptionUpdate(tokenId, _expirations[tokenId]);
    }

    /// @inheritdoc IERC5643
    function expiresAt(uint256 tokenId) external view override returns (uint64) {
        _requireOwned(tokenId);
        return _expirations[tokenId];
    }

    /// @inheritdoc IERC5643
    function isRenewable(uint256 tokenId) external view override returns (bool) {
        _requireOwned(tokenId);
        return _renewable[tokenId];
    }

    /// @notice Checks if a subscription is currently active
    /// @param tokenId The token ID to check
    /// @return True if the subscription is active (not expired)
    function isActive(uint256 tokenId) external view returns (bool) {
        _requireOwned(tokenId);
        return _expirations[tokenId] > block.timestamp;
    }

    /// @notice Checks if a user has an active subscription to a content piece
    /// @param user The user address to check
    /// @param contentId The content ID to check
    /// @return True if the user has an active subscription
    function hasActiveSubscription(address user, uint256 contentId) external view returns (bool) {
        uint256 balance = balanceOf(user);
        for (uint256 i = 0; i < balance; i++) {
            uint256 tokenId = tokenOfOwnerByIndex(user, i);
            if (tokenContentId[tokenId] == contentId && _expirations[tokenId] > block.timestamp) {
                return true;
            }
        }
        return false;
    }

    // ============ Admin Functions ============

    /// @notice Sets the price for a content piece
    /// @param contentId The content ID to set price for
    /// @param price The price per 30-day unit in payment token decimals
    function setContentPrice(uint256 contentId, uint256 price) external onlyOwner {
        if (contentId == 0) revert InvalidContentId();
        contentPrice[contentId] = price;
        emit ContentPriceSet(contentId, price);
    }

    /// @notice Sets prices for multiple content pieces
    /// @param contentIds Array of content IDs
    /// @param prices Array of prices
    function setContentPrices(uint256[] calldata contentIds, uint256[] calldata prices) external onlyOwner {
        require(contentIds.length == prices.length, "Length mismatch");
        for (uint256 i = 0; i < contentIds.length; i++) {
            if (contentIds[i] == 0) revert InvalidContentId();
            contentPrice[contentIds[i]] = prices[i];
            emit ContentPriceSet(contentIds[i], prices[i]);
        }
    }

    /// @notice Updates the payment splitter address
    /// @param newSplitter The new payment splitter address
    function setPaymentSplitter(address newSplitter) external onlyOwner {
        if (newSplitter == address(0)) revert InvalidPaymentSplitter();
        address oldSplitter = paymentSplitter;
        paymentSplitter = newSplitter;
        emit PaymentSplitterUpdated(oldSplitter, newSplitter);
    }

    /// @notice Sets the base URI for token metadata
    /// @param baseURI The new base URI
    function setBaseURI(string calldata baseURI) external onlyOwner {
        _baseTokenURI = baseURI;
    }

    // ============ View Functions ============

    /// @notice Returns the total number of tokens minted
    function totalMinted() external view returns (uint256) {
        return _nextTokenId;
    }

    // ============ Internal Functions ============

    function _baseURI() internal view override returns (string memory) {
        return _baseTokenURI;
    }

    // ============ Overrides ============

    function _update(address to, uint256 tokenId, address auth)
        internal
        override(ERC721, ERC721Enumerable)
        returns (address)
    {
        return super._update(to, tokenId, auth);
    }

    function _increaseBalance(address account, uint128 value) internal override(ERC721, ERC721Enumerable) {
        super._increaseBalance(account, value);
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC721, ERC721Enumerable) returns (bool) {
        return interfaceId == type(IERC5643).interfaceId || super.supportsInterface(interfaceId);
    }
}

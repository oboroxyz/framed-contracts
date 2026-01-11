// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/FramedSubscriptionNFT.sol";
import "../src/FramedPaymentSplitter.sol";
import "./mocks/MockERC20.sol";

contract FramedSubscriptionNFTTest is Test {
    FramedSubscriptionNFT public nft;
    FramedPaymentSplitter public splitter;
    MockERC20 public usdc;

    address public owner = address(this);
    address public platform = address(0x1001);
    address public artist1 = address(0x2001);
    address public referrer = address(0x3001);
    address public subscriber = address(0x5001);

    uint256 public constant CONTENT_ID_1 = 1;
    uint256 public constant CONTENT_ID_2 = 2;
    uint256 public constant PRICE_PER_MONTH = 10 * 1e6; // 10 USDC

    function setUp() public {
        // Deploy mock USDC with 6 decimals
        usdc = new MockERC20("USD Coin", "USDC", 6);

        // Deploy splitter
        splitter = new FramedPaymentSplitter(address(usdc), platform);

        // Deploy NFT
        nft = new FramedSubscriptionNFT(address(usdc), address(splitter));

        // Configure splitter
        splitter.setContentArtist(CONTENT_ID_1, artist1);
        splitter.setContentArtist(CONTENT_ID_2, artist1);
        splitter.setAuthorizedCaller(address(nft), true);

        // Configure NFT
        nft.setContentPrice(CONTENT_ID_1, PRICE_PER_MONTH);
        nft.setContentPrice(CONTENT_ID_2, PRICE_PER_MONTH * 2); // 20 USDC per month

        // Mint USDC to subscriber
        usdc.mint(subscriber, 1000 * 1e6); // 1000 USDC

        // Approve NFT contract to spend subscriber's USDC
        vm.prank(subscriber);
        usdc.approve(address(nft), type(uint256).max);
    }

    function test_Constructor() public view {
        assertEq(address(nft.paymentToken()), address(usdc));
        assertEq(nft.paymentSplitter(), address(splitter));
        assertEq(nft.name(), "FRAMED Subscription");
        assertEq(nft.symbol(), "FRAMED");
    }

    function test_Mint() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0)); // 1 month, no referrer

        assertEq(nft.ownerOf(tokenId), subscriber);
        assertEq(nft.tokenContentId(tokenId), CONTENT_ID_1);
        assertTrue(nft.isActive(tokenId));
        assertTrue(nft.isRenewable(tokenId));

        // Check expiration is approximately 30 days from now
        uint64 expiration = nft.expiresAt(tokenId);
        assertApproxEqAbs(expiration, block.timestamp + 30 days, 1);
    }

    function test_MintWithReferrer() public {
        uint256 artistBefore = usdc.balanceOf(artist1);
        uint256 platformBefore = usdc.balanceOf(platform);
        uint256 referrerBefore = usdc.balanceOf(referrer);

        vm.prank(subscriber);
        nft.mint(CONTENT_ID_1, 1, referrer); // 1 month with referrer

        uint256 artistAfter = usdc.balanceOf(artist1);
        uint256 platformAfter = usdc.balanceOf(platform);
        uint256 referrerAfter = usdc.balanceOf(referrer);

        // 10 USDC total: 85% artist, 10% platform, 5% referrer
        assertEq(artistAfter - artistBefore, 8.5 * 1e6);
        assertEq(platformAfter - platformBefore, 1 * 1e6);
        assertEq(referrerAfter - referrerBefore, 0.5 * 1e6);
    }

    function test_MintMultipleMonths() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 3, address(0)); // 3 months

        // Check expiration is approximately 90 days from now
        uint64 expiration = nft.expiresAt(tokenId);
        assertApproxEqAbs(expiration, block.timestamp + 90 days, 1);

        // Check correct amount was charged (30 USDC)
        assertEq(usdc.balanceOf(subscriber), 970 * 1e6);
    }

    function test_RenewSubscription() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        uint64 originalExpiration = nft.expiresAt(tokenId);

        // Renew for 30 more days
        vm.prank(subscriber);
        nft.renewSubscription(tokenId, 30 days);

        uint64 newExpiration = nft.expiresAt(tokenId);
        assertEq(newExpiration, originalExpiration + 30 days);
    }

    function test_RenewExpiredSubscription() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        // Fast forward past expiration
        vm.warp(block.timestamp + 60 days);

        assertFalse(nft.isActive(tokenId));

        // Renew the expired subscription
        vm.prank(subscriber);
        nft.renewSubscription(tokenId, 30 days);

        // New expiration should be 30 days from now (not from old expiration)
        uint64 newExpiration = nft.expiresAt(tokenId);
        assertApproxEqAbs(newExpiration, block.timestamp + 30 days, 1);
        assertTrue(nft.isActive(tokenId));
    }

    function test_CancelSubscription() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        assertTrue(nft.isRenewable(tokenId));

        vm.prank(subscriber);
        nft.cancelSubscription(tokenId);

        assertFalse(nft.isRenewable(tokenId));
        // Subscription is still active until expiration
        assertTrue(nft.isActive(tokenId));
    }

    function test_CancelledSubscriptionCannotRenew() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        vm.prank(subscriber);
        nft.cancelSubscription(tokenId);

        vm.prank(subscriber);
        vm.expectRevert(FramedSubscriptionNFT.SubscriptionNotRenewable.selector);
        nft.renewSubscription(tokenId, 30 days);
    }

    function test_HasActiveSubscription() public {
        assertFalse(nft.hasActiveSubscription(subscriber, CONTENT_ID_1));

        vm.prank(subscriber);
        nft.mint(CONTENT_ID_1, 1, address(0));

        assertTrue(nft.hasActiveSubscription(subscriber, CONTENT_ID_1));
        assertFalse(nft.hasActiveSubscription(subscriber, CONTENT_ID_2));

        // Fast forward past expiration
        vm.warp(block.timestamp + 31 days);

        assertFalse(nft.hasActiveSubscription(subscriber, CONTENT_ID_1));
    }

    function test_SetContentPrice() public {
        uint256 newPrice = 50 * 1e6; // 50 USDC
        nft.setContentPrice(CONTENT_ID_1, newPrice);
        assertEq(nft.contentPrice(CONTENT_ID_1), newPrice);
    }

    function test_SetContentPrices() public {
        uint256[] memory contentIds = new uint256[](2);
        uint256[] memory prices = new uint256[](2);

        contentIds[0] = 100;
        contentIds[1] = 101;
        prices[0] = 15 * 1e6;
        prices[1] = 25 * 1e6;

        nft.setContentPrices(contentIds, prices);

        assertEq(nft.contentPrice(100), 15 * 1e6);
        assertEq(nft.contentPrice(101), 25 * 1e6);
    }

    function test_SetPaymentSplitter() public {
        address newSplitter = address(0x9999);
        nft.setPaymentSplitter(newSplitter);
        assertEq(nft.paymentSplitter(), newSplitter);
    }

    function test_SetBaseURI() public {
        nft.setBaseURI("https://api.frmd.to/metadata/");

        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        assertEq(nft.tokenURI(tokenId), "https://api.frmd.to/metadata/0");
    }

    function test_RevertInvalidContentId() public {
        vm.prank(subscriber);
        vm.expectRevert(FramedSubscriptionNFT.InvalidContentId.selector);
        nft.mint(0, 1, address(0));
    }

    function test_RevertInvalidDuration() public {
        vm.prank(subscriber);
        vm.expectRevert(FramedSubscriptionNFT.InvalidDuration.selector);
        nft.mint(CONTENT_ID_1, 0, address(0)); // Less than MIN_DURATION

        vm.prank(subscriber);
        vm.expectRevert(FramedSubscriptionNFT.InvalidDuration.selector);
        nft.mint(CONTENT_ID_1, 13, address(0)); // More than MAX_DURATION
    }

    function test_RevertContentNotConfigured() public {
        uint256 unconfiguredContentId = 9999;
        vm.prank(subscriber);
        vm.expectRevert(FramedSubscriptionNFT.ContentNotConfigured.selector);
        nft.mint(unconfiguredContentId, 1, address(0));
    }

    function test_RevertNotTokenOwner() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        address notOwner = address(0x8888);
        vm.prank(notOwner);
        vm.expectRevert(FramedSubscriptionNFT.NotTokenOwner.selector);
        nft.cancelSubscription(tokenId);
    }

    function test_SupportsInterface() public view {
        // ERC721
        assertTrue(nft.supportsInterface(0x80ac58cd));
        // ERC721Enumerable
        assertTrue(nft.supportsInterface(0x780e9d63));
        // IERC5643
        assertTrue(nft.supportsInterface(type(IERC5643).interfaceId));
    }

    function test_TransferSubscription() public {
        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, 1, address(0));

        address newOwner = address(0x7777);
        vm.prank(subscriber);
        nft.transferFrom(subscriber, newOwner, tokenId);

        assertEq(nft.ownerOf(tokenId), newOwner);
        assertTrue(nft.hasActiveSubscription(newOwner, CONTENT_ID_1));
        assertFalse(nft.hasActiveSubscription(subscriber, CONTENT_ID_1));
    }

    function test_TotalMinted() public {
        assertEq(nft.totalMinted(), 0);

        vm.prank(subscriber);
        nft.mint(CONTENT_ID_1, 1, address(0));
        assertEq(nft.totalMinted(), 1);

        vm.prank(subscriber);
        nft.mint(CONTENT_ID_2, 1, address(0));
        assertEq(nft.totalMinted(), 2);
    }

    function testFuzz_Mint(uint64 durationUnits) public {
        vm.assume(durationUnits >= 1 && durationUnits <= 12);

        vm.prank(subscriber);
        uint256 tokenId = nft.mint(CONTENT_ID_1, durationUnits, address(0));

        uint64 expectedExpiration = uint64(block.timestamp) + (durationUnits * 30 days);
        assertEq(nft.expiresAt(tokenId), expectedExpiration);
    }
}

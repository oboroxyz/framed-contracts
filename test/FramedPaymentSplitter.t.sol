// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/FramedPaymentSplitter.sol";
import "./mocks/MockERC20.sol";

contract FramedPaymentSplitterTest is Test {
    FramedPaymentSplitter public splitter;
    MockERC20 public usdc;

    address public owner = address(this);
    address public platform = address(0x1001);
    address public artist1 = address(0x2001);
    address public artist2 = address(0x2002);
    address public referrer = address(0x3001);
    address public collaborator = address(0x4001);
    address public subscriber = address(0x5001);

    uint256 public constant CONTENT_ID_1 = 1;
    uint256 public constant CONTENT_ID_2 = 2;

    function setUp() public {
        // Deploy mock USDC with 6 decimals
        usdc = new MockERC20("USD Coin", "USDC", 6);

        // Deploy splitter
        splitter = new FramedPaymentSplitter(address(usdc), platform);

        // Register content artists
        splitter.setContentArtist(CONTENT_ID_1, artist1);
        splitter.setContentArtist(CONTENT_ID_2, artist2);

        // Authorize this contract as a caller (simulating NFT contract)
        splitter.setAuthorizedCaller(address(this), true);

        // Mint USDC to this contract for distribution
        usdc.mint(address(splitter), 1000000 * 1e6); // 1M USDC
    }

    function test_Constructor() public view {
        assertEq(address(splitter.USDC()), address(usdc));
        assertEq(splitter.platformAddress(), platform);
        assertEq(splitter.owner(), owner);
    }

    function test_DefaultSplitWithReferrer() public {
        (address[] memory recipients, uint256[] memory shares) = splitter.getEffectiveSplit(CONTENT_ID_1, referrer);

        assertEq(recipients.length, 3);
        assertEq(recipients[0], artist1);
        assertEq(recipients[1], platform);
        assertEq(recipients[2], referrer);

        assertEq(shares[0], 8500); // 85% artist
        assertEq(shares[1], 1000); // 10% platform
        assertEq(shares[2], 500); // 5% referrer
    }

    function test_DefaultSplitWithoutReferrer() public {
        (address[] memory recipients, uint256[] memory shares) = splitter.getEffectiveSplit(CONTENT_ID_1, address(0));

        assertEq(recipients.length, 2);
        assertEq(recipients[0], artist1);
        assertEq(recipients[1], platform);

        assertEq(shares[0], 9000); // 90% artist
        assertEq(shares[1], 1000); // 10% platform
    }

    function test_DistributeWithReferrer() public {
        uint256 amount = 100 * 1e6; // 100 USDC

        uint256 artistBefore = usdc.balanceOf(artist1);
        uint256 platformBefore = usdc.balanceOf(platform);
        uint256 referrerBefore = usdc.balanceOf(referrer);

        splitter.distribute(CONTENT_ID_1, amount, referrer);

        uint256 artistAfter = usdc.balanceOf(artist1);
        uint256 platformAfter = usdc.balanceOf(platform);
        uint256 referrerAfter = usdc.balanceOf(referrer);

        assertEq(artistAfter - artistBefore, 85 * 1e6); // 85 USDC
        assertEq(platformAfter - platformBefore, 10 * 1e6); // 10 USDC
        assertEq(referrerAfter - referrerBefore, 5 * 1e6); // 5 USDC
    }

    function test_DistributeWithoutReferrer() public {
        uint256 amount = 100 * 1e6; // 100 USDC

        uint256 artistBefore = usdc.balanceOf(artist1);
        uint256 platformBefore = usdc.balanceOf(platform);

        splitter.distribute(CONTENT_ID_1, amount, address(0));

        uint256 artistAfter = usdc.balanceOf(artist1);
        uint256 platformAfter = usdc.balanceOf(platform);

        assertEq(artistAfter - artistBefore, 90 * 1e6); // 90 USDC
        assertEq(platformAfter - platformBefore, 10 * 1e6); // 10 USDC
    }

    function test_SetContentSplit() public {
        address[] memory recipients = new address[](3);
        uint256[] memory shares = new uint256[](3);

        recipients[0] = artist1;
        recipients[1] = collaborator;
        recipients[2] = platform;

        shares[0] = 6000; // 60% artist
        shares[1] = 3000; // 30% collaborator
        shares[2] = 1000; // 10% platform

        vm.prank(artist1);
        splitter.setContentSplit(CONTENT_ID_1, recipients, shares);

        (address[] memory resultRecipients, uint256[] memory resultShares) =
            splitter.getEffectiveSplit(CONTENT_ID_1, address(0));

        assertEq(resultRecipients.length, 3);
        assertEq(resultRecipients[0], artist1);
        assertEq(resultRecipients[1], collaborator);
        assertEq(resultRecipients[2], platform);

        assertEq(resultShares[0], 6000);
        assertEq(resultShares[1], 3000);
        assertEq(resultShares[2], 1000);
    }

    function test_SetArtistDefault() public {
        address[] memory recipients = new address[](2);
        uint256[] memory shares = new uint256[](2);

        recipients[0] = artist1;
        recipients[1] = platform;

        shares[0] = 9000; // 90% artist
        shares[1] = 1000; // 10% platform

        vm.prank(artist1);
        splitter.setArtistDefault(recipients, shares);

        // Create a new content for this artist
        uint256 newContentId = 999;
        splitter.setContentArtist(newContentId, artist1);

        (address[] memory resultRecipients, uint256[] memory resultShares) =
            splitter.getEffectiveSplit(newContentId, address(0));

        assertEq(resultRecipients.length, 2);
        assertEq(resultRecipients[0], artist1);
        assertEq(resultRecipients[1], platform);

        assertEq(resultShares[0], 9000);
        assertEq(resultShares[1], 1000);
    }

    function test_LockContentSplit() public {
        address[] memory recipients = new address[](2);
        uint256[] memory shares = new uint256[](2);

        recipients[0] = artist1;
        recipients[1] = platform;

        shares[0] = 9000;
        shares[1] = 1000;

        vm.prank(artist1);
        splitter.setContentSplit(CONTENT_ID_1, recipients, shares);

        vm.prank(artist1);
        splitter.lockContentSplit(CONTENT_ID_1);

        // Try to modify locked split - should revert
        vm.prank(artist1);
        vm.expectRevert(FramedPaymentSplitter.SplitLocked.selector);
        splitter.setContentSplit(CONTENT_ID_1, recipients, shares);
    }

    function test_RevertUnauthorizedCaller() public {
        vm.prank(subscriber);
        vm.expectRevert(FramedPaymentSplitter.UnauthorizedCaller.selector);
        splitter.distribute(CONTENT_ID_1, 100 * 1e6, address(0));
    }

    function test_RevertContentNotConfigured() public {
        uint256 unknownContentId = 9999;
        vm.expectRevert(FramedPaymentSplitter.ContentNotConfigured.selector);
        splitter.distribute(unknownContentId, 100 * 1e6, address(0));
    }

    function test_RevertInvalidSharesSum() public {
        address[] memory recipients = new address[](2);
        uint256[] memory shares = new uint256[](2);

        recipients[0] = artist1;
        recipients[1] = platform;

        shares[0] = 8000; // Only 80%
        shares[1] = 1000; // 10% - total is 90%, not 100%

        vm.prank(artist1);
        vm.expectRevert(FramedPaymentSplitter.SharesSumInvalid.selector);
        splitter.setContentSplit(CONTENT_ID_1, recipients, shares);
    }

    function test_SetPlatformAddress() public {
        address newPlatform = address(0x9999);
        splitter.setPlatformAddress(newPlatform);
        assertEq(splitter.platformAddress(), newPlatform);
    }

    function test_SetContentArtists() public {
        uint256[] memory contentIds = new uint256[](2);
        address[] memory artists = new address[](2);

        contentIds[0] = 100;
        contentIds[1] = 101;
        artists[0] = artist1;
        artists[1] = artist2;

        splitter.setContentArtists(contentIds, artists);

        assertEq(splitter.contentArtist(100), artist1);
        assertEq(splitter.contentArtist(101), artist2);
    }

    function test_EmergencyWithdraw() public {
        uint256 amount = 1000 * 1e6;
        usdc.mint(address(splitter), amount);

        uint256 balanceBefore = usdc.balanceOf(owner);
        splitter.emergencyWithdraw(address(usdc), owner, amount);
        uint256 balanceAfter = usdc.balanceOf(owner);

        assertEq(balanceAfter - balanceBefore, amount);
    }

    function testFuzz_Distribute(uint256 amount) public {
        vm.assume(amount > 0 && amount <= 1000000 * 1e6);

        uint256 artistBefore = usdc.balanceOf(artist1);
        uint256 platformBefore = usdc.balanceOf(platform);

        splitter.distribute(CONTENT_ID_1, amount, address(0));

        uint256 artistAfter = usdc.balanceOf(artist1);
        uint256 platformAfter = usdc.balanceOf(platform);

        // Total distributed should equal amount (accounting for rounding)
        uint256 totalDistributed = (artistAfter - artistBefore) + (platformAfter - platformBefore);
        assertEq(totalDistributed, amount);
    }
}

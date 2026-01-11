// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC5643 {
    /// @notice Emitted when a subscription expiration changes
    /// @param tokenId The token ID for which the subscription was updated
    /// @param expiration The new expiration timestamp
    event SubscriptionUpdate(uint256 indexed tokenId, uint64 expiration);

    /// @notice Renews the subscription for a token
    /// @param tokenId The token ID to renew
    /// @param duration The duration in seconds to extend the subscription
    function renewSubscription(uint256 tokenId, uint64 duration) external payable;

    /// @notice Cancels the subscription for a token
    /// @param tokenId The token ID to cancel
    function cancelSubscription(uint256 tokenId) external payable;

    /// @notice Gets the expiration date of a subscription
    /// @param tokenId The token ID to check
    /// @return The expiration timestamp of the subscription
    function expiresAt(uint256 tokenId) external view returns (uint64);

    /// @notice Checks if a subscription is renewable
    /// @param tokenId The token ID to check
    /// @return True if the subscription is renewable
    function isRenewable(uint256 tokenId) external view returns (bool);
}

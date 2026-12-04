// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {StableCoinEngineV1} from "./StableCoinEngineV1.sol";

contract StableCoinEngineV2 is StableCoinEngineV1 {
    error InvalidTreasury(address treasury);
    error TreasuryNotConfigured();

    uint256 public constant MINT_FEE_BPS = 50;
    uint256 private constant BPS_DENOMINATOR = 10_000;

    address public treasury;

    event TreasuryConfigured(address indexed treasury);
    event MintFeeCharged(address indexed user, address indexed treasury, uint256 fee);

    function initializeV2(address treasury_) external onlyOwner reinitializer(2) {
        if (treasury_ == address(0) || treasury_ == address(this)) {
            revert InvalidTreasury(treasury_);
        }

        treasury = treasury_;
        emit TreasuryConfigured(treasury_);
    }

    function mintStableCoin(uint256 amount) external override {
        if (amount == 0) revert ZeroAmount();

        address feeRecipient = treasury;
        if (feeRecipient == address(0)) revert TreasuryNotConfigured();

        uint256 resultingDebt = debt[msg.sender] + amount;
        uint256 borrowingLimit = getBorrowingLimit(msg.sender);
        if (resultingDebt > borrowingLimit) {
            revert BorrowLimitExceeded(resultingDebt, borrowingLimit);
        }

        uint256 fee = Math.mulDiv(amount, MINT_FEE_BPS, BPS_DENOMINATOR);
        debt[msg.sender] = resultingDebt;
        stableCoin.mint(msg.sender, amount - fee);

        if (fee != 0) {
            stableCoin.mint(feeRecipient, fee);
            emit MintFeeCharged(msg.sender, feeRecipient, fee);
        }

        emit StableCoinMinted(msg.sender, amount);
    }
}

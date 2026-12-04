// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {StableCoin} from "./StableCoin.sol";

interface IEthUsdPriceFeed {
    function decimals() external view returns (uint8);

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80);
}

contract StableCoinEngineV1 is OwnableUpgradeable, UUPSUpgradeable {
    using SafeERC20 for IERC20;

    error InvalidContract(address target);
    error ZeroAmount();
    error InvalidOracleMaxAge();
    error InvalidOraclePrice(int256 answer);
    error InvalidOracleTimestamp(uint256 updatedAt);
    error StaleOraclePrice(uint256 updatedAt);
    error UnsupportedOracleDecimals(uint8 decimals);
    error BorrowLimitExceeded(uint256 resultingDebt, uint256 borrowingLimit);
    error RepaymentExceedsDebt(uint256 requested, uint256 outstanding);
    error InsufficientCollateral(uint256 requested, uint256 available);
    error PositionNotLiquidatable(address borrower);

    IERC20 public weth;
    StableCoin public stableCoin;
    address public ethUsdPriceFeed;
    mapping(address => uint256) public collateralDeposited;
    uint256 public oracleMaxAge;
    mapping(address => uint256) public debt;

    event CollateralDeposited(address indexed user, uint256 amount);
    event StableCoinMinted(address indexed user, uint256 amount);
    event DebtRepaid(address indexed user, uint256 amount);
    event CollateralWithdrawn(address indexed user, uint256 amount);
    event PositionLiquidated(
        address indexed borrower,
        address indexed liquidator,
        uint256 debtRepaid,
        uint256 collateralSeized
    );

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address weth_,
        address stableCoin_,
        address ethUsdPriceFeed_,
        address admin_,
        uint256 oracleMaxAge_
    ) external initializer {
        if (weth_.code.length == 0) revert InvalidContract(weth_);
        if (stableCoin_.code.length == 0) revert InvalidContract(stableCoin_);
        if (ethUsdPriceFeed_.code.length == 0) revert InvalidContract(ethUsdPriceFeed_);
        if (oracleMaxAge_ == 0) revert InvalidOracleMaxAge();

        __Ownable_init(admin_);
        __UUPSUpgradeable_init();

        weth = IERC20(weth_);
        stableCoin = StableCoin(stableCoin_);
        ethUsdPriceFeed = ethUsdPriceFeed_;
        oracleMaxAge = oracleMaxAge_;
    }

    function depositCollateral(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();

        collateralDeposited[msg.sender] += amount;
        weth.safeTransferFrom(msg.sender, address(this), amount);

        emit CollateralDeposited(msg.sender, amount);
    }

    function mintStableCoin(uint256 amount) external virtual {
        if (amount == 0) revert ZeroAmount();

        uint256 resultingDebt = debt[msg.sender] + amount;
        uint256 borrowingLimit = getBorrowingLimit(msg.sender);
        if (resultingDebt > borrowingLimit) {
            revert BorrowLimitExceeded(resultingDebt, borrowingLimit);
        }

        debt[msg.sender] = resultingDebt;
        stableCoin.mint(msg.sender, amount);

        emit StableCoinMinted(msg.sender, amount);
    }

    function repayDebt(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();

        uint256 outstanding = debt[msg.sender];
        if (amount > outstanding) revert RepaymentExceedsDebt(amount, outstanding);

        debt[msg.sender] = outstanding - amount;
        _collectAndBurn(amount);

        emit DebtRepaid(msg.sender, amount);
    }

    function withdrawCollateral(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();

        uint256 available = collateralDeposited[msg.sender];
        if (amount > available) revert InsufficientCollateral(amount, available);

        collateralDeposited[msg.sender] = available - amount;

        uint256 outstanding = debt[msg.sender];
        if (outstanding != 0) {
            uint256 borrowingLimit = getBorrowingLimit(msg.sender);
            if (outstanding > borrowingLimit) {
                revert BorrowLimitExceeded(outstanding, borrowingLimit);
            }
        }

        weth.safeTransfer(msg.sender, amount);

        emit CollateralWithdrawn(msg.sender, amount);
    }

    function liquidate(address borrower) external {
        uint256 outstanding = debt[borrower];
        uint256 collateral = collateralDeposited[borrower];
        if (outstanding == 0 || collateral == 0) {
            revert PositionNotLiquidatable(borrower);
        }

        uint256 collateralValue = getUsdValue(collateral);
        if (outstanding <= collateralValue / 2) {
            revert PositionNotLiquidatable(borrower);
        }

        uint256 targetValue = outstanding + outstanding / 10;
        uint256 collateralToSeize = collateral;
        if (targetValue < collateralValue) {
            collateralToSeize = Math.mulDiv(collateral, targetValue, collateralValue);
        }

        debt[borrower] = 0;
        collateralDeposited[borrower] = collateral - collateralToSeize;

        _collectAndBurn(outstanding);
        weth.safeTransfer(msg.sender, collateralToSeize);

        emit PositionLiquidated(borrower, msg.sender, outstanding, collateralToSeize);
    }

    function getBorrowingLimit(address user) public view returns (uint256) {
        uint256 collateral = collateralDeposited[user];
        if (collateral == 0) return 0;

        return getUsdValue(collateral) / 2;
    }

    function getUsdValue(uint256 wethAmount) public view returns (uint256) {
        IEthUsdPriceFeed feed = IEthUsdPriceFeed(ethUsdPriceFeed);
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();

        if (answer <= 0) revert InvalidOraclePrice(answer);
        if (updatedAt == 0 || updatedAt > block.timestamp) {
            revert InvalidOracleTimestamp(updatedAt);
        }
        if (block.timestamp - updatedAt > oracleMaxAge) {
            revert StaleOraclePrice(updatedAt);
        }

        uint8 feedDecimals = feed.decimals();
        if (feedDecimals > 18) revert UnsupportedOracleDecimals(feedDecimals);

        return Math.mulDiv(wethAmount, uint256(answer), 10 ** uint256(feedDecimals));
    }

    function _collectAndBurn(uint256 amount) private {
        IERC20(address(stableCoin)).safeTransferFrom(msg.sender, address(this), amount);
        stableCoin.burn(amount);
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}
}

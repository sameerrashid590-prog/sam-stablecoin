// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";
import {MockDepositWETH} from "./StableCoinEngineV1.t.sol";

contract RepaymentTestPriceFeed {
    bool private available = true;
    int256 private price = 2_000e8;

    function setUnavailable() external {
        available = false;
    }

    function setPrice(int256 newPrice) external {
        price = newPrice;
    }

    function decimals() external pure returns (uint8) {
        return 8;
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        require(available, "Oracle unavailable");
        return (1, price, block.timestamp, block.timestamp, 1);
    }
}

contract LiquidationCaller {
    function execute(
        StableCoin token,
        StableCoinEngineV1 engine,
        address borrower,
        uint256 amount
    ) external {
        token.approve(address(engine), amount);
        engine.liquidate(borrower);
    }
}

contract StableCoinRepaymentTest {
    MockDepositWETH private weth;
    StableCoin private token;
    StableCoinEngineV1 private engine;
    RepaymentTestPriceFeed private feed;

    function setUp() public {
        weth = new MockDepositWETH();
        feed = new RepaymentTestPriceFeed();

        token = StableCoin(address(new ERC1967Proxy(
            address(new StableCoin()),
            abi.encodeCall(StableCoin.initialize, ("Sam Stablecoin", "SAMUSD", address(this)))
        )));

        engine = StableCoinEngineV1(address(new ERC1967Proxy(
            address(new StableCoinEngineV1()),
            abi.encodeCall(
                StableCoinEngineV1.initialize,
                (address(weth), address(token), address(feed), address(this), 1 hours)
            )
        )));

        token.configureEngine(address(engine));
        weth.approve(address(engine), 1 ether);
        engine.depositCollateral(1 ether);
        engine.mintStableCoin(1_000 ether);
    }

    function testPartialRepaymentBurnsTokensAndAllowsSafeWithdrawal() public {
        token.approve(address(engine), 500 ether);
        engine.repayDebt(500 ether);
        engine.withdrawCollateral(0.5 ether);

        require(engine.debt(address(this)) == 500 ether, "Wrong remaining debt");
        require(token.balanceOf(address(this)) == 500 ether, "Wrong borrower balance");
        require(token.totalSupply() == 500 ether, "Wrong supply after burn");
        require(token.balanceOf(address(engine)) == 0, "Engine retained SAMUSD");
        require(engine.collateralDeposited(address(this)) == 0.5 ether, "Wrong collateral");
        require(weth.balanceOf(address(engine)) == 0.5 ether, "Wrong engine WETH balance");
    }

    function testRepaymentWithoutApprovalLeavesDebtUnchanged() public {
        (bool success,) = address(engine).call(
            abi.encodeCall(StableCoinEngineV1.repayDebt, (500 ether))
        );

        require(!success, "Repayment should require approval");
        require(engine.debt(address(this)) == 1_000 ether, "Debt changed");
        require(token.totalSupply() == 1_000 ether, "Supply changed");
    }

    function testWithdrawalThatUndercollateralizesDebtReverts() public {
        (bool success, bytes memory revertData) = address(engine).call(
            abi.encodeCall(StableCoinEngineV1.withdrawCollateral, (0.5 ether))
        );

        require(!success, "Unsafe withdrawal succeeded");
        require(
            keccak256(revertData) == keccak256(
                abi.encodeWithSelector(
                    StableCoinEngineV1.BorrowLimitExceeded.selector, 1_000 ether, 500 ether
                )
            ),
            "Wrong withdrawal error"
        );
        require(engine.collateralDeposited(address(this)) == 1 ether, "Collateral changed");
        require(weth.balanceOf(address(engine)) == 1 ether, "Engine WETH changed");
    }

    function testFullRepaymentAndWithdrawalWorkDuringOracleOutage() public {
        feed.setUnavailable();

        token.approve(address(engine), 1_000 ether);
        engine.repayDebt(1_000 ether);
        engine.withdrawCollateral(1 ether);

        require(engine.debt(address(this)) == 0, "Debt remains");
        require(token.totalSupply() == 0, "Supply remains");
        require(engine.collateralDeposited(address(this)) == 0, "Collateral remains");
        require(weth.balanceOf(address(this)) == 2 ether, "WETH was not returned");
    }

    function testPriceDropAllowsLiquidation() public {
        LiquidationCaller liquidator = new LiquidationCaller();
        token.transfer(address(liquidator), 1_000 ether);

        feed.setPrice(1_250e8);
        liquidator.execute(token, engine, address(this), 1_000 ether);

        require(engine.debt(address(this)) == 0, "Debt remains");
        require(token.totalSupply() == 0, "SAMUSD was not burned");
        require(weth.balanceOf(address(liquidator)) == 0.88 ether, "Wrong WETH payout");
        require(engine.collateralDeposited(address(this)) == 0.12 ether, "Wrong remaining collateral");
        require(weth.balanceOf(address(engine)) == 0.12 ether, "Wrong engine WETH balance");
    }
}

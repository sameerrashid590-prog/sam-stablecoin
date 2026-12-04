// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";
import {MockDepositWETH} from "./StableCoinEngineV1.t.sol";

interface VmRiskChecks {
    function warp(uint256 timestamp) external;
    function expectRevert(bytes calldata revertData) external;
}

contract RiskCheckPriceFeed {
    int256 private price = 2_000e8;
    uint256 private updatedAt = block.timestamp;

    function setRound(int256 newPrice, uint256 newUpdatedAt) external {
        price = newPrice;
        updatedAt = newUpdatedAt;
    }

    function decimals() external pure returns (uint8) {
        return 8;
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (1, price, updatedAt, updatedAt, 1);
    }
}

contract StableCoinRiskChecksTest {
    VmRiskChecks private constant vm =
        VmRiskChecks(address(uint160(uint256(keccak256("hevm cheat code")))));

    StableCoin private token;
    StableCoinEngineV1 private engine;
    RiskCheckPriceFeed private feed;

    function setUp() public {
        vm.warp(10_000);
        MockDepositWETH weth = new MockDepositWETH();
        feed = new RiskCheckPriceFeed();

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
    }

    function testStalePriceBlocksMinting() public {
        vm.warp(10_000 + 1 hours + 1);

        vm.expectRevert(
            abi.encodeWithSelector(StableCoinEngineV1.StaleOraclePrice.selector, 10_000)
        );
        engine.mintStableCoin(400 ether);

        require(engine.debt(address(this)) == 0, "Debt changed");
        require(token.totalSupply() == 0, "Supply changed");
    }

    function testZeroPriceBlocksMinting() public {
        feed.setRound(0, block.timestamp);

        vm.expectRevert(
            abi.encodeWithSelector(StableCoinEngineV1.InvalidOraclePrice.selector, int256(0))
        );
        engine.mintStableCoin(400 ether);
    }

    function testPositionAtBorrowingLimitCannotBeLiquidated() public {
        engine.mintStableCoin(1_000 ether);

        vm.expectRevert(
            abi.encodeWithSelector(StableCoinEngineV1.PositionNotLiquidatable.selector, address(this))
        );
        engine.liquidate(address(this));

        require(engine.debt(address(this)) == 1_000 ether, "Debt changed");
        require(engine.collateralDeposited(address(this)) == 1 ether, "Collateral changed");
    }
}

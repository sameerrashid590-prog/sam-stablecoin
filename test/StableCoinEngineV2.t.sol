// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";
import {StableCoinEngineV2} from "../src/StableCoinEngineV2.sol";
import {MockDepositWETH, MockEthUsdPriceFeed} from "./StableCoinEngineV1.t.sol";

contract StableCoinEngineV2Test {
    address private constant TREASURY = address(0xBEEF);

    MockDepositWETH private weth;
    StableCoin private token;
    StableCoinEngineV1 private engine;

    function setUp() public {
        weth = new MockDepositWETH();
        MockEthUsdPriceFeed feed = new MockEthUsdPriceFeed();

        token = StableCoin(address(new ERC1967Proxy(
            address(new StableCoin()),
            abi.encodeCall(
                StableCoin.initialize,
                ("Sam Stablecoin", "SAMUSD", address(this))
            )
        )));

        engine = StableCoinEngineV1(address(new ERC1967Proxy(
            address(new StableCoinEngineV1()),
            abi.encodeCall(
                StableCoinEngineV1.initialize,
                (address(weth), address(token), address(feed), address(this), 1 hours)
            )
        )));

        token.configureEngine(address(engine));
        weth.approve(address(engine), 2 ether);
        engine.depositCollateral(1 ether);
        engine.mintStableCoin(100 ether);
    }

    function testUpgradePreservesPositionAndSplitsNewMint() public {
        StableCoinEngineV2 upgraded = _upgrade();

        require(address(upgraded) == address(engine), "Engine proxy changed");
        require(address(upgraded.stableCoin()) == address(token), "Token proxy changed");
        require(token.engine() == address(upgraded), "Mint authority changed");
        require(upgraded.owner() == address(this), "Owner changed");
        require(upgraded.collateralDeposited(address(this)) == 1 ether, "Collateral changed");
        require(weth.balanceOf(address(upgraded)) == 1 ether, "Engine WETH changed");
        require(upgraded.debt(address(this)) == 100 ether, "Existing debt changed");
        require(token.balanceOf(address(this)) == 100 ether, "Existing balance changed");

        upgraded.mintStableCoin(400 ether);

        require(upgraded.debt(address(this)) == 500 ether, "Wrong total debt");
        require(token.balanceOf(address(this)) == 498 ether, "Wrong borrower balance");
        require(token.balanceOf(TREASURY) == 2 ether, "Wrong treasury fee");
        require(token.totalSupply() == 500 ether, "Wrong total supply");
    }

    function testDepositAfterUpgradeDoesNotChargeMintFee() public {
        StableCoinEngineV2 upgraded = _upgrade();
        upgraded.depositCollateral(1 ether);

        require(upgraded.collateralDeposited(address(this)) == 2 ether, "Wrong collateral");
        require(upgraded.debt(address(this)) == 100 ether, "Debt changed");
        require(token.balanceOf(TREASURY) == 0, "Treasury received a fee");
        require(token.totalSupply() == 100 ether, "Supply changed");
    }

    function _upgrade() private returns (StableCoinEngineV2) {
        StableCoinEngineV2 implementation = new StableCoinEngineV2();

        engine.upgradeToAndCall(
            address(implementation),
            abi.encodeCall(StableCoinEngineV2.initializeV2, (TREASURY))
        );

        return StableCoinEngineV2(address(engine));
    }
}

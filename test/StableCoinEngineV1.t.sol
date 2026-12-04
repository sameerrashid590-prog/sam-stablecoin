// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";

contract MockDepositWETH is ERC20 {
    constructor() ERC20("Mock Wrapped Ether", "mWETH") {
        _mint(msg.sender, 2 ether);
    }
}

contract MockEthUsdPriceFeed {
    function decimals() external pure returns (uint8) {
        return 8;
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (1, 2_000e8, block.timestamp, block.timestamp, 1);
    }
}

contract StableCoinEngineV1Test {
    MockDepositWETH private weth;
    StableCoin private token;
    StableCoinEngineV1 private engine;

    function setUp() public {
        weth = new MockDepositWETH();
        MockEthUsdPriceFeed feed = new MockEthUsdPriceFeed();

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
    }

    function testDepositUpdatesLedgerAndProxyBalance() public {
        _depositOneWeth();

        require(engine.collateralDeposited(address(this)) == 1 ether, "Wrong collateral ledger");
        require(weth.balanceOf(address(engine)) == 1 ether, "Wrong proxy WETH balance");
        require(weth.balanceOf(address(this)) == 1 ether, "Wrong depositor WETH balance");
    }

    function testDepositWithoutApprovalLeavesLedgerUnchanged() public {
        (bool success,) = address(engine).call(
            abi.encodeCall(StableCoinEngineV1.depositCollateral, (1 ether))
        );

        require(!success, "Deposit should revert without approval");
        require(engine.collateralDeposited(address(this)) == 0, "Collateral should be zero");
        require(weth.balanceOf(address(engine)) == 0, "Proxy should hold no WETH");
    }

    function testGetUsdValueUsesFeedDecimals() public view {
        require(engine.getUsdValue(0.5 ether) == 1_000 ether, "Wrong USD value");
    }

    function testMintAtBorrowingLimitSendsFullAmount() public {
        _depositOneWeth();
        engine.mintStableCoin(400 ether);
        engine.mintStableCoin(600 ether);

        require(engine.getBorrowingLimit(address(this)) == 1_000 ether, "Wrong borrowing limit");
        require(engine.debt(address(this)) == 1_000 ether, "Wrong debt");
        require(token.balanceOf(address(this)) == 1_000 ether, "Wrong balance");
        require(token.totalSupply() == 1_000 ether, "Wrong supply");
    }

    function testMintAboveCumulativeLimitLeavesDebtAndBalanceUnchanged() public {
        _depositOneWeth();
        engine.mintStableCoin(400 ether);

        (bool success, bytes memory revertData) = address(engine).call(
            abi.encodeCall(StableCoinEngineV1.mintStableCoin, (601 ether))
        );
        bytes memory expectedError = abi.encodeWithSelector(
            StableCoinEngineV1.BorrowLimitExceeded.selector, 1_001 ether, 1_000 ether
        );

        require(!success, "Mint should exceed the limit");
        require(keccak256(revertData) == keccak256(expectedError), "Wrong borrow-limit error");
        require(engine.debt(address(this)) == 400 ether, "Debt changed");
        require(token.balanceOf(address(this)) == 400 ether, "Token balance changed");
    }

    function _depositOneWeth() private {
        weth.approve(address(engine), 1 ether);
        engine.depositCollateral(1 ether);
    }
}

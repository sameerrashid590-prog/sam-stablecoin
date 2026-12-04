// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";

interface VmDeployV1 {
    function startBroadcast(address signer) external;
    function stopBroadcast() external;
}

contract DeployV1 {
    VmDeployV1 private constant vm =
        VmDeployV1(address(uint160(uint256(keccak256("hevm cheat code")))));

    address private constant SEPOLIA_WETH = 0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14;
    address private constant SEPOLIA_ETH_USD = 0x694AA1769357215DE4FAC081bf1f309aDC325306;

    struct Deployment {
        address tokenImplementation;
        address tokenProxy;
        address engineImplementation;
        address engineProxy;
        uint256 oneWethUsdValue;
    }

    function run(address deployer, uint256 oracleMaxAge)
        external
        returns (Deployment memory result)
    {
        require(block.chainid == 11155111, "Use Ethereum Sepolia");
        require(deployer != address(0), "Missing deployer");

        IERC20Metadata weth = IERC20Metadata(SEPOLIA_WETH);
        require(weth.decimals() == 18, "Unexpected WETH decimals");
        require(keccak256(bytes(weth.symbol())) == keccak256("WETH"), "Unexpected WETH symbol");

        vm.startBroadcast(deployer);

        result.tokenImplementation = address(new StableCoin());
        result.tokenProxy = address(new ERC1967Proxy(
            result.tokenImplementation,
            abi.encodeCall(StableCoin.initialize, ("Sam Stablecoin", "SAMUSD", deployer))
        ));

        result.engineImplementation = address(new StableCoinEngineV1());
        result.engineProxy = address(new ERC1967Proxy(
            result.engineImplementation,
            abi.encodeCall(
                StableCoinEngineV1.initialize,
                (SEPOLIA_WETH, result.tokenProxy, SEPOLIA_ETH_USD, deployer, oracleMaxAge)
            )
        ));

        StableCoin token = StableCoin(result.tokenProxy);
        token.configureEngine(result.engineProxy);

        vm.stopBroadcast();

        StableCoinEngineV1 engine = StableCoinEngineV1(result.engineProxy);
        require(token.owner() == deployer, "Wrong token owner");
        require(engine.owner() == deployer, "Wrong engine owner");
        require(token.engine() == result.engineProxy, "Wrong mint authority");
        require(address(engine.stableCoin()) == result.tokenProxy, "Wrong token binding");

        result.oneWethUsdValue = engine.getUsdValue(1 ether);
        require(result.oneWethUsdValue > 0, "Missing live WETH valuation");
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {StableCoinEngineV1} from "../src/StableCoinEngineV1.sol";
import {StableCoinEngineV2} from "../src/StableCoinEngineV2.sol";

interface VmUpgradeEngineV2 {
    function envAddress(string calldata name) external view returns (address);
    function envUint(string calldata name) external view returns (uint256);
    function envOr(string calldata name, bool defaultValue) external view returns (bool);
    function addr(uint256 privateKey) external pure returns (address);
    function startBroadcast(address signer) external;
    function startBroadcast(uint256 privateKey) external;
    function stopBroadcast() external;
    function load(address target, bytes32 slot) external view returns (bytes32);
}

contract UpgradeEngineV2 {
    VmUpgradeEngineV2 private constant vm =
        VmUpgradeEngineV2(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes32 private constant IMPLEMENTATION_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    struct EngineState {
        address token;
        address weth;
        address feed;
        uint256 maxAge;
        uint256 collateral;
        uint256 debt;
    }

    function run() external returns (address newImplementation) {
        require(block.chainid == 11155111, "Use Ethereum Sepolia");

        address engineProxy = vm.envAddress("ENGINE_PROXY");
        address admin = vm.envAddress("DEPLOYER_ADDRESS");
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        require(treasury != address(0) && treasury != engineProxy, "Invalid treasury");

        StableCoinEngineV1 engine = StableCoinEngineV1(engineProxy);
        require(engine.owner() == admin, "Wrong engine admin");
        require(address(engine.stableCoin()) == vm.envAddress("TOKEN_PROXY"), "Wrong token proxy");
        require(engine.stableCoin().engine() == engineProxy, "Wrong token binding");

        EngineState memory beforeUpgrade = _readState(engine, admin);

        _startBroadcast(admin);
        newImplementation = address(new StableCoinEngineV2());
        engine.upgradeToAndCall(
            newImplementation,
            abi.encodeCall(StableCoinEngineV2.initializeV2, (treasury))
        );
        vm.stopBroadcast();

        StableCoinEngineV2 upgraded = StableCoinEngineV2(engineProxy);
        require(_implementation(engineProxy) == newImplementation, "Wrong implementation");
        require(upgraded.owner() == admin, "Admin changed");
        require(upgraded.treasury() == treasury, "Wrong treasury");
        require(upgraded.MINT_FEE_BPS() == 50, "Wrong mint fee");
        require(
            keccak256(abi.encode(_readState(upgraded, admin))) ==
                keccak256(abi.encode(beforeUpgrade)),
            "Engine state changed"
        );
    }

    function _startBroadcast(address admin) private {
        if (vm.envOr("SIGN_WITH_ENV_KEY", false)) {
            uint256 privateKey = vm.envUint("SEPOLIA_PRIVATE_KEY");
            require(vm.addr(privateKey) == admin, "Key does not match engine admin");
            vm.startBroadcast(privateKey);
        } else {
            vm.startBroadcast(admin);
        }
    }

    function _readState(StableCoinEngineV1 engine, address admin)
        private
        view
        returns (EngineState memory)
    {
        return EngineState({
            token: address(engine.stableCoin()),
            weth: address(engine.weth()),
            feed: engine.ethUsdPriceFeed(),
            maxAge: engine.oracleMaxAge(),
            collateral: engine.collateralDeposited(admin),
            debt: engine.debt(admin)
        });
    }

    function _implementation(address proxy) private view returns (address) {
        return address(uint160(uint256(vm.load(proxy, IMPLEMENTATION_SLOT))));
    }
}

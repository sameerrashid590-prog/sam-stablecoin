// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngineV2} from "../src/StableCoinEngineV2.sol";

interface VmCheckV2Mint {
    function envAddress(string calldata name) external view returns (address);
    function envUint(string calldata name) external view returns (uint256);
    function addr(uint256 key) external pure returns (address);
    function startBroadcast(uint256 key) external;
    function stopBroadcast() external;
}

contract CheckV2Mint {
    VmCheckV2Mint private constant vm =
        VmCheckV2Mint(address(uint160(uint256(keccak256("hevm cheat code")))));

    function run() external {
        require(block.chainid == 11155111, "Use Sepolia");

        StableCoinEngineV2 engine = StableCoinEngineV2(vm.envAddress("ENGINE_PROXY"));
        StableCoin token = engine.stableCoin();
        address treasury = engine.treasury();
        uint256 key = vm.envUint("SEPOLIA_PRIVATE_KEY");
        address borrower = vm.addr(key);

        require(borrower == vm.envAddress("DEPLOYER_ADDRESS"), "Wrong signer");
        require(treasury == vm.envAddress("TREASURY_ADDRESS"), "Wrong treasury");
        require(treasury != borrower, "Use separate borrower and treasury accounts");
        require(engine.weth().balanceOf(borrower) >= 0.01 ether, "Need 0.01 WETH");

        uint256 debtBefore = engine.debt(borrower);
        uint256 borrowerBefore = token.balanceOf(borrower);
        uint256 treasuryBefore = token.balanceOf(treasury);

        vm.startBroadcast(key);
        require(engine.weth().approve(address(engine), 0.01 ether), "Approval failed");
        engine.depositCollateral(0.01 ether);
        engine.mintStableCoin(1 ether);
        vm.stopBroadcast();

        require(engine.debt(borrower) == debtBefore + 1 ether, "Wrong debt increase");
        require(token.balanceOf(borrower) == borrowerBefore + 0.995 ether, "Wrong borrower amount");
        require(token.balanceOf(treasury) == treasuryBefore + 0.005 ether, "Wrong treasury fee");
    }
}

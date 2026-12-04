// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {StableCoin} from "../src/StableCoin.sol";

contract EngineStub {
    function mint(StableCoin token, uint256 amount) external {
        token.mint(address(this), amount);
    }

    function burn(StableCoin token, uint256 amount) external {
        token.burn(amount);
    }
}

contract StableCoinTest {
    StableCoin private implementation;
    StableCoin private token;
    EngineStub private engine;

    function setUp() public {
        implementation = new StableCoin();
        token = StableCoin(
            address(
                new ERC1967Proxy(
                    address(implementation),
                    abi.encodeCall(StableCoin.initialize, ("Sam Stablecoin", "SAMUSD", address(this)))
                )
            )
        );
        engine = new EngineStub();
    }

    function testInitializationLocksImplementationAndProxy() public {
        require(token.owner() == address(this));
        require(keccak256(bytes(token.symbol())) == keccak256("SAMUSD"));
        require(token.totalSupply() == 0);
        bytes memory data = abi.encodeCall(StableCoin.initialize, ("Other", "OTHER", address(this)));
        (bool implementationInitialized,) = address(implementation).call(data);
        (bool proxyReinitialized,) = address(token).call(data);
        require(!implementationInitialized && !proxyReinitialized);
    }

    function testOnlyConfiguredEngineCanMintAndBurn() public {
        token.configureEngine(address(engine));
        (bool minted,) = address(token).call(abi.encodeCall(StableCoin.mint, (address(this), 1)));
        (bool burned,) = address(token).call(abi.encodeCall(StableCoin.burn, (0)));
        (bool reconfigured,) = address(token).call(abi.encodeCall(StableCoin.configureEngine, (address(this))));
        require(!minted && !burned && !reconfigured);
        engine.mint(token, 5 ether);
        engine.burn(token, 2 ether);
        require(token.balanceOf(address(engine)) == 3 ether && token.totalSupply() == 3 ether);
    }

    function testOnlyOwnerCanUpgradeAndProxyRetainsState() public {
        token.configureEngine(address(engine));
        engine.mint(token, 5 ether);
        StableCoin next = new StableCoin();
        token.transferOwnership(address(engine));
        (bool nonOwnerUpgraded,) =
            address(token).call(abi.encodeWithSignature("upgradeToAndCall(address,bytes)", address(next), bytes("")));
        require(!nonOwnerUpgraded);
        // The test confirms the owner path in a separate proxy controlled by this contract.
        StableCoin ownerToken = StableCoin(
            address(
                new ERC1967Proxy(
                    address(implementation),
                    abi.encodeCall(StableCoin.initialize, ("Sam Stablecoin", "SAMUSD", address(this)))
                )
            )
        );
        ownerToken.configureEngine(address(engine));
        engine.mint(ownerToken, 5 ether);
        ownerToken.upgradeToAndCall(address(next), "");
        require(ownerToken.engine() == address(engine) && ownerToken.balanceOf(address(engine)) == 5 ether);
    }
}

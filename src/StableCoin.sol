// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

contract StableCoin is ERC20Upgradeable, OwnableUpgradeable, UUPSUpgradeable {
    error InvalidEngine(address engine);
    error EngineAlreadyConfigured();
    error OnlyEngine(address caller);

    address public engine;

    event EngineConfigured(address indexed engine);

    modifier onlyEngine() {
        if (msg.sender != engine) revert OnlyEngine(msg.sender);
        _;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(string calldata name_, string calldata symbol_, address admin) external initializer {
        __ERC20_init(name_, symbol_);
        __Ownable_init(admin);
        __UUPSUpgradeable_init();
    }

    function configureEngine(address engineProxy) external onlyOwner {
        if (engine != address(0)) revert EngineAlreadyConfigured();
        if (engineProxy == address(this) || engineProxy.code.length == 0) revert InvalidEngine(engineProxy);
        engine = engineProxy;
        emit EngineConfigured(engineProxy);
    }

    function mint(address recipient, uint256 amount) external onlyEngine {
        _mint(recipient, amount);
    }

    function burn(uint256 amount) external onlyEngine {
        _burn(msg.sender, amount);
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}
}

// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "../base/HedronsPool.sol";
import "../hts/HederaTokenService.sol";
import "../hts/HederaResponseCodes.sol";
import "../libraries/HedronsTypes.sol";

/// @title HedronsNFT — HTS-backed collection + on-chain pool ledger
/// @dev Pre-mint 10k NFTs to this contract via SDK script; assign serials from pool on mint/fusion.
contract HedronsNFT is HedronsPool, HederaTokenService, ReentrancyGuard {
    address public htsToken;
    bool public useHts;

    mapping(address => mapping(uint256 => bool)) public isApprovedForSerial;

    event HtsTokenLinked(address indexed token);
    event NftTransferred(address indexed from, address indexed to, uint256 indexed serial);

    constructor(address admin) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(POOL_MANAGER_ROLE, admin);
    }

    function setHtsToken(address token, bool enableHts) external onlyRole(DEFAULT_ADMIN_ROLE) {
        htsToken = token;
        useHts = enableHts;
        emit HtsTokenLinked(token);
    }

    function grantPoolManager(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _grantRole(POOL_MANAGER_ROLE, account);
    }

    function _htsTransfer(address from, address to, uint256 serial) internal {
        if (!useHts || htsToken == address(0)) return;
        int64 rc = _transferNFT(htsToken, from, to, int64(uint64(serial)));
        require(rc == HederaResponseCodes.SUCCESS, "HTS transfer failed");
    }

    function transferSerialTo(address to, uint256 serial) external onlyRole(POOL_MANAGER_ROLE) {
        address from = ownerOfSerial[serial];
        require(from != address(0), "In pool");
        ownerOfSerial[serial] = to;
        _htsTransfer(from, to, serial);
        emit NftTransferred(from, to, serial);
    }

    function custodyTransfer(address from, address to, uint256 serial) external onlyRole(POOL_MANAGER_ROLE) {
        require(ownerOfSerial[serial] == from, "Not owner");
        ownerOfSerial[serial] = to;
        _htsTransfer(from, to, serial);
        emit NftTransferred(from, to, serial);
    }

    /// @notice Assign serial from pool and HTS-transfer to recipient
    function deliverFromPool(address to, HedronsTypes.Tier tier, uint256 randomWord)
        external
        onlyRole(POOL_MANAGER_ROLE)
        returns (uint256 serial)
    {
        serial = assignFromPool(to, tier, randomWord);
        if (useHts && htsToken != address(0)) {
            _htsTransfer(address(this), to, serial);
        }
    }

    function wipeSerial(address holder, uint256 serial) external onlyRole(POOL_MANAGER_ROLE) {
        require(ownerOfSerial[serial] == holder, "Not holder");
        if (useHts && htsToken != address(0)) {
            int64[] memory nums = new int64[](1);
            nums[0] = int64(uint64(serial));
            int64 rc = _wipeNFT(htsToken, holder, nums);
            require(rc == HederaResponseCodes.SUCCESS, "Wipe failed");
        }
        returnSerialToPool(serial);
    }
}

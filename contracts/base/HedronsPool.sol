// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "../libraries/HedronsTypes.sol";
import "../libraries/HedronsRandom.sol";
import "../interfaces/IHedronsPool.sol";

/// @title HedronsPool — mint pool tracking (10k cap, self-replenishing)
abstract contract HedronsPool is AccessControl, IHedronsPool {
    using HedronsTypes for HedronsTypes.Tier;
    using HedronsRandom for uint256;

    bytes32 public constant POOL_MANAGER_ROLE = keccak256("POOL_MANAGER_ROLE");

    uint256 public totalEverMinted;
    uint256 public inCirculation;
    uint256 public serialsInPool;
    uint256 public transcendInCirculation;
    bool public poolInitialized;

    /// @dev serial => tier from pre-generated metadata index
    mapping(uint256 => HedronsTypes.Tier) public tierOf;

    /// @dev serial => current owner (address(0) = in pool / treasury)
    mapping(uint256 => address) public ownerOfSerial;

    mapping(uint256 => bool) public isEarlyStaker;

    /// @dev Available serials per tier for assignment
    mapping(HedronsTypes.Tier => uint256[]) internal _availableByTier;

    uint256 internal _earlyStakerCount;

    event SerialReturnedToPool(uint256 indexed serial, HedronsTypes.Tier tier);
    event SerialAssigned(address indexed to, uint256 indexed serial, HedronsTypes.Tier tier);
    event TierIndexLoaded(uint256 count);

    error PoolEmpty(HedronsTypes.Tier tier);
    error TranscendCapReached();
    error SerialNotInPool(uint256 serial);
    error SerialInUse(uint256 serial);

    function inPool() public view returns (uint256) {
        return serialsInPool;
    }

    /// @notice Load tier per serial from off-chain metadata index (deploy script)
    function loadTierBatch(
        uint256[] calldata serials,
        HedronsTypes.Tier[] calldata tiers
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(serials.length == tiers.length, "Length mismatch");
        for (uint256 i = 0; i < serials.length; i++) {
            uint256 s = serials[i];
            require(s > 0 && s <= HedronsTypes.MAX_SUPPLY, "Invalid serial");
            tierOf[s] = tiers[i];
        }
        emit TierIndexLoaded(serials.length);
    }

    /// @notice Initialize serials 1..maxSerial into pool at launch (before any user mint)
    function initializePool(uint256 maxSerial) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(maxSerial > 0 && maxSerial <= HedronsTypes.MAX_SUPPLY, "Invalid max");
        require(!poolInitialized, "Already initialized");
        poolInitialized = true;
        for (uint256 s = 1; s <= maxSerial; s++) {
            ownerOfSerial[s] = address(0);
            _pushAvailable(tierOf[s], s);
        }
    }

    function _pushAvailable(HedronsTypes.Tier tier, uint256 serial) internal {
        _availableByTier[tier].push(serial);
        serialsInPool++;
    }

    function _popAvailable(HedronsTypes.Tier tier, uint256 randomWord) internal returns (uint256 serial) {
        uint256[] storage arr = _availableByTier[tier];
        if (arr.length == 0) revert PoolEmpty(tier);
        uint256 idx = randomWord % arr.length;
        serial = arr[idx];
        arr[idx] = arr[arr.length - 1];
        arr.pop();
        serialsInPool--;
    }

    function assignFromPool(
        address to,
        HedronsTypes.Tier requiredTier,
        uint256 randomWord
    ) public onlyRole(POOL_MANAGER_ROLE) returns (uint256 serial) {
        if (requiredTier == HedronsTypes.Tier.TRANSCEND) {
            if (transcendInCirculation >= HedronsTypes.TRANSCEND_CAP) {
                revert TranscendCapReached();
            }
        }
        serial = _popAvailable(requiredTier, randomWord);
        ownerOfSerial[serial] = to;
        inCirculation++;
        totalEverMinted++;
        if (requiredTier == HedronsTypes.Tier.TRANSCEND) {
            transcendInCirculation++;
        }
        emit SerialAssigned(to, serial, requiredTier);
    }

    function returnSerialToPool(uint256 serial) public onlyRole(POOL_MANAGER_ROLE) {
        HedronsTypes.Tier t = tierOf[serial];
        address prev = ownerOfSerial[serial];
        if (prev == address(0)) revert SerialNotInPool(serial);

        if (t == HedronsTypes.Tier.TRANSCEND && transcendInCirculation > 0) {
            transcendInCirculation--;
        }
        ownerOfSerial[serial] = address(0);
        inCirculation--;
        _pushAvailable(t, serial);
        emit SerialReturnedToPool(serial, t);
    }

    function consumeSerial(uint256 serial) external onlyRole(POOL_MANAGER_ROLE) {
        address prev = ownerOfSerial[serial];
        if (prev == address(0)) revert SerialNotInPool(serial);
        HedronsTypes.Tier t = tierOf[serial];
        if (t == HedronsTypes.Tier.TRANSCEND && transcendInCirculation > 0) {
            transcendInCirculation--;
        }
        ownerOfSerial[serial] = address(0);
        inCirculation--;
        // Serial returns to pool via returnSerialToPool — consume only clears holder
    }

    function markEarlyStaker(uint256 serial) external onlyRole(POOL_MANAGER_ROLE) {
        require(_earlyStakerCount < HedronsTypes.EARLY_STAKER_CAP, "Early staker cap");
        require(!isEarlyStaker[serial], "Already marked");
        isEarlyStaker[serial] = true;
        _earlyStakerCount++;
    }

    function availableCount(HedronsTypes.Tier tier) external view returns (uint256) {
        return _availableByTier[tier].length;
    }
}

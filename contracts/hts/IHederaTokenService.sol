// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

interface IHederaTokenService {
    function transferNFT(
        address token,
        address sender,
        address recipient,
        int64 serialNumber
    ) external returns (int64 responseCode);

    function transferFromNFT(
        address token,
        address sender,
        address receiver,
        int64 serialNumber
    ) external returns (int64 responseCode);

    function mintToken(
        address token,
        uint64 amount,
        bytes[] memory metadata
    ) external returns (int64 responseCode, uint64 newTotalSupply, int64[] memory serialNumbers);

    function burnToken(
        address token,
        uint64 amount,
        int64[] memory serialNumbers
    ) external returns (int64 responseCode, uint64 newTotalSupply);

    function wipeTokenAccountNFT(
        address token,
        address account,
        int64[] memory serialNumbers
    ) external returns (int64 responseCode);

    function associateToken(address account, address token) external returns (int64 responseCode);

    function isAssociated(address account, address token) external view returns (int64 responseCode, bool associated);
}

// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import "./IHederaTokenService.sol";
import "./HederaResponseCodes.sol";

abstract contract HederaTokenService {
    address internal constant HTS_PRECOMPILE = address(0x167);

    function _transferNFT(
        address token,
        address sender,
        address recipient,
        int64 serial
    ) internal returns (int64) {
        (bool ok, bytes memory ret) = HTS_PRECOMPILE.call(
            abi.encodeWithSelector(
                IHederaTokenService.transferFromNFT.selector,
                token,
                sender,
                recipient,
                serial
            )
        );
        return ok ? abi.decode(ret, (int64)) : HederaResponseCodes.UNKNOWN;
    }

    function _mintNFT(address token, bytes[] memory metadata)
        internal
        returns (int64 rc, int64[] memory serials)
    {
        (bool ok, bytes memory ret) = HTS_PRECOMPILE.call(
            abi.encodeWithSelector(IHederaTokenService.mintToken.selector, token, uint64(0), metadata)
        );
        if (!ok) return (HederaResponseCodes.UNKNOWN, new int64[](0));
        uint64 supply;
        (rc, supply, serials) = abi.decode(ret, (int64, uint64, int64[]));
        supply;
    }

    function _burnNFT(address token, int64[] memory serials) internal returns (int64) {
        (bool ok, bytes memory ret) = HTS_PRECOMPILE.call(
            abi.encodeWithSelector(IHederaTokenService.burnToken.selector, token, uint64(0), serials)
        );
        if (!ok) return HederaResponseCodes.UNKNOWN;
        (int64 rc,) = abi.decode(ret, (int64, uint64));
        return rc;
    }

    function _wipeNFT(address token, address account, int64[] memory serials) internal returns (int64) {
        (bool ok, bytes memory ret) = HTS_PRECOMPILE.call(
            abi.encodeWithSelector(
                IHederaTokenService.wipeTokenAccountNFT.selector,
                token,
                account,
                serials
            )
        );
        return ok ? abi.decode(ret, (int64)) : HederaResponseCodes.UNKNOWN;
    }

    function _associate(address account, address token) internal returns (int64) {
        (bool ok, bytes memory ret) = HTS_PRECOMPILE.call(
            abi.encodeWithSelector(IHederaTokenService.associateToken.selector, account, token)
        );
        return ok ? abi.decode(ret, (int64)) : HederaResponseCodes.UNKNOWN;
    }
}

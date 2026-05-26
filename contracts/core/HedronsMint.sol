// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "./HedronsNFT.sol";
import "../libraries/HedronsTypes.sol";
import "../libraries/HedronsRandom.sol";
import "../interfaces/IHedronsVRF.sol";

/// @title HedronsMint — standard / early bird / bundles / referral discount
contract HedronsMint is AccessControl, ReentrancyGuard, EIP712 {
    using HedronsTypes for HedronsTypes.Tier;
    using HedronsRandom for uint256;

    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    bytes32 private constant REFERRAL_TYPEHASH =
        keccak256("ReferralDiscount(address referee,address referrer,bytes32 codeHash)");

    HedronsNFT public immutable nft;
    IHedronsVRF public immutable vrf;
    address public treasury;
    address public referralSigner;

    uint256 public earlyBirdMinted;
    bool public mintPaused;

    struct PendingMint {
        address buyer;
        HedronsTypes.MintMode mode;
        uint8 quantity;
        bool pending;
    }

    mapping(uint256 => PendingMint) public pendingMints;
    mapping(address => bool) public hasMinted;
    mapping(address => bool) public usedReferral;
    mapping(bytes32 => bool) public fulfilledTags;

    event MintRequested(uint256 indexed requestId, address indexed buyer, HedronsTypes.MintMode mode);
    event MintFulfilled(address indexed buyer, uint256 indexed serial, HedronsTypes.Tier tier);
    event GodPackMint(address indexed to, uint256 indexed serial, HedronsTypes.Tier tier);

    error MintPaused();
    error EarlyBirdSoldOut();
    error InsufficientPayment();
    error InvalidReferral();
    error SelfReferral();
    error VrfNotReady();

    constructor(
        address admin,
        HedronsNFT nft_,
        IHedronsVRF vrf_,
        address treasury_
    ) EIP712("HedronsMint", "1") {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        nft = nft_;
        vrf = vrf_;
        treasury = treasury_;
    }

    receive() external payable {}

    function setReferralSigner(address signer) external onlyRole(DEFAULT_ADMIN_ROLE) {
        referralSigner = signer;
    }

    function setTreasury(address t) external onlyRole(DEFAULT_ADMIN_ROLE) {
        treasury = t;
    }

    function setMintPaused(bool paused) external onlyRole(OPERATOR_ROLE) {
        mintPaused = paused;
    }

    function standardMint() external payable nonReentrant returns (uint256 requestId) {
        if (mintPaused) revert MintPaused();
        _requirePayment(HedronsTypes.PRICE_STANDARD_MINT);
        return _requestMint(msg.sender, HedronsTypes.MintMode.STANDARD, 1);
    }

    function earlyBirdMint() external payable nonReentrant returns (uint256 requestId) {
        if (mintPaused) revert MintPaused();
        if (earlyBirdMinted >= HedronsTypes.EARLY_BIRD_CAP) revert EarlyBirdSoldOut();
        _requirePayment(HedronsTypes.PRICE_EARLY_BIRD_MINT);
        earlyBirdMinted++;
        return _requestMint(msg.sender, HedronsTypes.MintMode.EARLY_BIRD, 1);
    }

    function bundleStandardMint5() external payable nonReentrant returns (uint256 requestId) {
        if (mintPaused) revert MintPaused();
        _requirePayment(HedronsTypes.BUNDLE_5_STANDARD);
        return _requestMint(msg.sender, HedronsTypes.MintMode.STANDARD, 5);
    }

    function bundleEarlyBirdMint5() external payable nonReentrant returns (uint256 requestId) {
        if (mintPaused) revert MintPaused();
        if (earlyBirdMinted + 5 > HedronsTypes.EARLY_BIRD_CAP) revert EarlyBirdSoldOut();
        earlyBirdMinted += 5;
        _requirePayment(HedronsTypes.BUNDLE_5_EARLY_BIRD);
        return _requestMint(msg.sender, HedronsTypes.MintMode.EARLY_BIRD, 5);
    }

    function mintWithReferral(
        bytes32 codeHash,
        address referrer,
        bytes calldata signature
    ) external payable nonReentrant returns (uint256 requestId) {
        if (mintPaused) revert MintPaused();
        if (referrer == msg.sender) revert SelfReferral();
        if (usedReferral[msg.sender]) revert InvalidReferral();
        _verifyReferral(msg.sender, referrer, codeHash, signature);
        usedReferral[msg.sender] = true;
        uint256 price = HedronsTypes.PRICE_STANDARD_MINT;
        if (price > HedronsTypes.REFERRAL_DISCOUNT_TINYBAR) {
            price -= HedronsTypes.REFERRAL_DISCOUNT_TINYBAR;
        } else {
            price = 0;
        }
        _requirePayment(price);
        return _requestMint(msg.sender, HedronsTypes.MintMode.STANDARD, 1);
    }

    /// @dev God pack — event/referral only; OPERATOR triggers after off-chain validation
    function godPackMint(address to) external onlyRole(OPERATOR_ROLE) returns (uint256 requestId) {
        bytes32 tag = keccak256(abi.encodePacked("GOD", to, block.number));
        requestId = vrf.requestRandomWords(tag, 1);
        pendingMints[requestId] = PendingMint({
            buyer: to,
            mode: HedronsTypes.MintMode.GOD_PACK,
            quantity: 1,
            pending: true
        });
        emit MintRequested(requestId, to, HedronsTypes.MintMode.GOD_PACK);
        return requestId;
    }

    function hedronPullMint(address buyer) external onlyRole(OPERATOR_ROLE) returns (uint256 requestId) {
        return _requestMint(buyer, HedronsTypes.MintMode.STANDARD, 1);
    }

    function fulfillMint(uint256 requestId) external nonReentrant {
        PendingMint storage p = pendingMints[requestId];
        require(p.pending, "No pending mint");
        (bool ok, uint256[] memory words) = vrf.getRequestStatus(requestId);
        if (!ok) revert VrfNotReady();

        for (uint8 i = 0; i < p.quantity; i++) {
            uint256 word = words[i % words.length];
            HedronsTypes.Tier tier = _rollTier(p.mode, word);
            uint256 serial = nft.deliverFromPool(p.buyer, tier, word >> 128);
            emit MintFulfilled(p.buyer, serial, tier);
        }
        p.pending = false;
        hasMinted[p.buyer] = true;
    }

    function _requestMint(address buyer, HedronsTypes.MintMode mode, uint8 qty)
        internal
        returns (uint256 requestId)
    {
        bytes32 tag = keccak256(abi.encodePacked("MINT", buyer, mode, qty, block.number));
        requestId = vrf.requestRandomWords(tag, qty);
        pendingMints[requestId] = PendingMint({buyer: buyer, mode: mode, quantity: qty, pending: true});
        emit MintRequested(requestId, buyer, mode);
    }

    function _rollTier(HedronsTypes.MintMode mode, uint256 word) internal pure returns (HedronsTypes.Tier) {
        if (mode == HedronsTypes.MintMode.EARLY_BIRD) return HedronsRandom.rollEarlyBirdTier(word);
        if (mode == HedronsTypes.MintMode.GOD_PACK) return HedronsRandom.rollGodPackTier(word);
        return HedronsRandom.rollStandardMintTier(word);
    }

    function _requirePayment(uint256 amount) internal {
        if (msg.value < amount) revert InsufficientPayment();
        if (msg.value > amount) {
            (bool sent,) = payable(msg.sender).call{value: msg.value - amount}("");
            require(sent, "Refund failed");
        }
        if (amount > 0 && treasury != address(0)) {
            (bool ok,) = payable(treasury).call{value: amount}("");
            require(ok, "Treasury transfer failed");
        }
    }

    function _verifyReferral(
        address referee,
        address referrer,
        bytes32 codeHash,
        bytes calldata signature
    ) internal view {
        bytes32 structHash = keccak256(abi.encode(REFERRAL_TYPEHASH, referee, referrer, codeHash));
        bytes32 digest = _hashTypedDataV4(structHash);
        address signer = ECDSA.recover(digest, signature);
        if (signer != referralSigner) revert InvalidReferral();
    }
}

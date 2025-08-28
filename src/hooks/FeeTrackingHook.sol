// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.26;

import {CustodyHook} from "./CustodyHook.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {RolesHook} from "./RolesHook.sol";

/**
 * @title Fee Tracking Hook
 * @notice Hook that tracks fees earned from liquidity provision and lending yield
 * todo: consider decoupling from AaveHook
 */
abstract contract FeeTrackingHook is CustodyHook, RolesHook {
    event FeesTracked(uint256 feeDelta);
    event FeesCollected(uint256 liquidityCollected, uint256 amount0, uint256 amount1, address treasury);

    using SafeCast for *;
    // measured in liquidity

    uint256 public unclaimedFees;
    uint256 public lastSeenAssets;
    // todo: switch to lower precision
    uint256 public fee_bps;

    constructor(uint256 _fee_bps) {
        fee_bps = _fee_bps;
    }

    // needs to be added on any method that can change liquidity of the pool
    modifier trackFeesBefore() {
        _trackFees();
        _;
    }

    // needs to be called after any method that can change liquidity of the pool
    modifier setAssetsAfter() {
        _;
        lastSeenAssets = totalAssets();
    }

    function setFeeBps(uint256 _fee_bps) external virtual onlyHookManager {
        require(_fee_bps <= 1e4, "Fee bps too high"); // 100% max
        fee_bps = _fee_bps;
    }

    // substracting fees from total assets so that new depositors don't get slashed
    // when we withdraw fees
    function totalAssets() public view virtual override returns (uint256) {
        return super.totalAssets() - unclaimedFees;
    }

    function _transferFees(uint128 amount0, uint128 amount1, address treasury) internal virtual;
    function getUnclaimedFees() public view virtual returns (int128 amount0, int128 amount1);

    function collectFees(address treasury)
        external
        virtual
        onlyHookManager
        returns (uint128 amount0, uint128 amount1)
    {
        (int128 _amount0, int128 _amount1) = getUnclaimedFees();
        require(_amount0 > 0 || _amount1 > 0, "No fees to collect");
        amount0 = _amount0.toUint128();
        amount1 = _amount1.toUint128();
        unclaimedFees = 0;
        _transferFees(amount0, amount1, treasury);
        lastSeenAssets = totalAssets();
        emit FeesCollected(unclaimedFees, amount0, amount1, treasury);
    }

    // needs to be called on any method that can change liquidity of the pool
    function _trackFees() internal {
        uint256 newProtocolLiquidity = totalAssets();
        if (newProtocolLiquidity <= lastSeenAssets) {
            return;
        }

        uint256 liquidityDelta = newProtocolLiquidity - lastSeenAssets;
        // todo: add ray math here
        uint256 fees = liquidityDelta * fee_bps / 1e4;
        unclaimedFees += fees;
        lastSeenAssets = newProtocolLiquidity;

        emit FeesTracked(fees);
    }

    function redeem(uint256 shares, address receiver, address owner)
        public
        virtual
        override
        trackFeesBefore
        setAssetsAfter
        returns (uint256 assets)
    {
        super.redeem(shares, receiver, owner);
    }
}

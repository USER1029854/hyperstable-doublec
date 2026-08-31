// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "./Common.sol";

interface IFeed { function fetchPrice() external view returns (uint256); }

/// LiquidationManagerV2._liquidate() takes the shortfall branch whenever
///     missingShares > 0  <=>  CR < 1e18 + (MCR-1e18)*liquidatorRewardBps
/// and, when buffer.deposits(vault) > 0, calls LiquidationBuffer.redeem().
/// redeem() is onlyRoles(REDEEMER_ROLE) and NO address has ever held that role,
/// so the whole liquidation reverts and the position can never be closed.
contract BufferRedeemTest is Test {
    uint8 constant VAULT = 3;
    address constant BORROWER = 0x081942c75ff82341Ab9f71D5DF8B1309F6dDBC3e;
    address constant FEED = 0xd8d5f4a082D78c12f2405b9a6FC7b080BF019Af6;
    address liquidator;
    address vaultAddr;
    address assetAddr;

    function setUp() public {
        vm.createSelectFork(vm.rpcUrl("hyper"));
        liquidator = makeAddr("liquidator");
        vaultAddr = IPM(PM).getVault(VAULT).addr;
        assetAddr = IVault(vaultAddr).asset();
    }

    function _setFeed(uint256 p) internal {
        vm.mockCall(FEED, abi.encodeWithSignature("fetchPrice()"), abi.encode(p));
    }

    /// sharePrice is linear in the oracle price; calibrate the constant live,
    /// then solve for the oracle price that puts BORROWER at `targetCr`.
    function _setCr(uint256 targetCr) internal {
        IPM.PositionData memory p = IPM(PM).getPosition(VAULT, BORROWER);
        uint256 k = IVault(vaultAddr).sharePrice() * 1e18 / IFeed(FEED).fetchPrice(); // sharePrice per 1e18 feed
        uint256 wantShare = targetCr * p.debtSnapshot / p.collateralSnapshot;
        _setFeed(wantShare * 1e18 / k);
    }

    function _cr() internal view returns (uint256) {
        IPM.PositionData memory p = IPM(PM).getPosition(VAULT, BORROWER);
        return p.collateralSnapshot * IVault(vaultAddr).sharePrice() / 1e18 * 1e18 / p.debtSnapshot;
    }

    function _deadzone() internal view returns (uint256) {
        (uint256 lr,) = ILM(LM_V2).liquidationConfiguration(VAULT);
        return 1e18 + (IPM(PM).getVault(VAULT).MCR - 1e18) * lr / 1e18;
    }

    function _fund() internal { deal(USH, liquidator, 10_000_000e18); }

    function test_calibration() public {
        emit log_named_uint("block", block.number);
        for (uint256 t = 130; t >= 95; t -= 5) {
            _setCr(t * 1e16);
            emit log_named_string(string.concat("target ", vm.toString(t)),
                string.concat("%  -> measured CR = ", vm.toString(_cr())));
        }
    }

    // ------------------------------------------------------------------ A: control
    function test_A_works_above_deadzone() public {
        _setCr(1.20e18);
        assertLt(_cr(), IPM(PM).getVault(VAULT).MCR, "liquidatable");
        assertGt(_cr(), _deadzone(), "above deadzone");
        _fund();
        uint256 before = IERC20m(assetAddr).balanceOf(liquidator);
        vm.prank(liquidator);
        ILM.LiquidationValues memory v = ILM(LM_V2).liquidate(VAULT, BORROWER, type(uint256).max);
        emit log_named_uint("measured CR", _crOf(v));
        emit log_named_uint("missingShares", v.missingShares);
        emit log_named_uint("collateral to liquidator", IERC20m(assetAddr).balanceOf(liquidator) - before);
        assertEq(v.missingShares, 0, "no shortfall here");
        assertEq(IPM(PM).getPosition(VAULT, BORROWER).debtSnapshot, 0, "position closed");
    }
    function _crOf(ILM.LiquidationValues memory v) internal pure returns (uint256) { return v.CR; }

    // ------------------------------------------------------------------ B: the bug
    function test_B_reverts_below_deadzone() public {
        _setCr(1.05e18);
        uint256 cr = _cr();
        emit log_named_uint("CR", cr);
        emit log_named_uint("deadzone", _deadzone());
        emit log_named_uint("buffer.deposits(3)", IBuf(BUFFER).deposits(VAULT));
        assertLt(cr, _deadzone(), "inside deadzone");
        assertGt(cr, 1e18, "collateral STILL exceeds debt");
        assertGt(IBuf(BUFFER).deposits(VAULT), 0, "buffer funded");
        _fund();
        uint256 debtBefore = IPM(PM).getPosition(VAULT, BORROWER).debtSnapshot;
        vm.prank(liquidator);
        vm.expectRevert(bytes4(0x82b42900)); // Unauthorized()
        ILM(LM_V2).liquidate(VAULT, BORROWER, type(uint256).max);
        emit log("liquidate() REVERTED Unauthorized() -- solvent position cannot be closed");
        assertEq(IPM(PM).getPosition(VAULT, BORROWER).debtSnapshot, debtBefore, "debt survives");
    }

    // ------------------------------------------- C: causal proof -- only the role bit changes
    function test_C_succeeds_once_REDEEMER_granted() public {
        _setCr(1.05e18);
        _fund();
        vm.prank(IBuf(BUFFER).owner());
        IBuf(BUFFER).grantRoles(LM_V2, 2);
        uint256 bufBefore = IBuf(BUFFER).deposits(VAULT);
        uint256 before = IERC20m(assetAddr).balanceOf(liquidator);
        vm.prank(liquidator);
        ILM.LiquidationValues memory v = ILM(LM_V2).liquidate(VAULT, BORROWER, type(uint256).max);
        emit log("liquidate() SUCCEEDED after granting REDEEMER_ROLE (nothing else changed)");
        emit log_named_uint("CR", v.CR);
        emit log_named_uint("missingShares", v.missingShares);
        emit log_named_uint("buffer.deposits before", bufBefore);
        emit log_named_uint("buffer.deposits after", IBuf(BUFFER).deposits(VAULT));
        emit log_named_uint("collateral to liquidator", IERC20m(assetAddr).balanceOf(liquidator) - before);
        assertGt(v.missingShares, 0, "shortfall branch taken");
        assertLt(IBuf(BUFFER).deposits(VAULT), bufBefore, "buffer absorbed the shortfall");
        assertEq(IPM(PM).getPosition(VAULT, BORROWER).debtSnapshot, 0, "position closed");
    }

    // ------------------------------------------------------------------ D: boundary
    function test_D_boundary_sweep() public {
        emit log_named_uint("MCR", IPM(PM).getVault(VAULT).MCR);
        emit log_named_uint("predicted deadzone (CR below)", _deadzone());
        uint256[12] memory crs = [uint256(1.29e18),1.20e18,1.10e18,1.08e18,1.0755e18,
                                  1.0751e18,1.0749e18,1.0745e18,1.05e18,1.02e18,1.001e18,0.95e18];
        for (uint256 i = 0; i < crs.length; i++) {
            uint256 s = vm.snapshotState();
            _setCr(crs[i]);
            uint256 measured = _cr();
            _fund();
            vm.prank(liquidator);
            try ILM(LM_V2).liquidate(VAULT, BORROWER, type(uint256).max) returns (ILM.LiquidationValues memory v) {
                emit log_named_string(string.concat("CR=", vm.toString(measured)),
                    string.concat("OK      missingShares=", vm.toString(v.missingShares)));
            } catch (bytes memory e) {
                emit log_named_string(string.concat("CR=", vm.toString(measured)),
                    string.concat("REVERT  ", vm.toString(e)));
            }
            vm.revertToState(s);
        }
    }
}

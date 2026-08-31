// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "./Common.sol";

contract Recon is Test {
    function setUp() public { vm.createSelectFork(vm.rpcUrl("hyper")); }

    function test_00_state() public {
        emit log_named_uint("fork block", block.number);
        emit log_named_address("PM.liquidationManager()", IPM(PM).liquidationManager());
        emit log_named_uint("buffer.rolesOf(LM_V2)", IBuf(BUFFER).rolesOf(LM_V2));
        emit log_named_uint("buffer.rolesOf(LM_V1)", IBuf(BUFFER).rolesOf(LM_V1));
        emit log_named_uint("buffer.rolesOf(owner)", IBuf(BUFFER).rolesOf(OWNER));
        emit log_named_uint("DEPOSITOR_ROLE", IBuf(BUFFER).DEPOSITOR_ROLE());
        emit log_named_uint("REDEEMER_ROLE", IBuf(BUFFER).REDEEMER_ROLE());
        for (uint8 i = 0; i < 10; i++) {
            IPM.VaultData memory v = IPM(PM).getVault(i);
            (uint256 lr, uint256 br) = ILM(LM_V2).liquidationConfiguration(i);
            uint256 dead = 1e18 + (v.MCR - 1e18) * lr / 1e18;
            emit log_named_string("----- vault", vm.toString(i));
            emit log_named_address("  vault addr", v.addr);
            emit log_named_uint("  MCR", v.MCR);
            emit log_named_uint("  debtSnapshot", v.debtSnapshot);
            emit log_named_uint("  liquidatorRewardBps", lr);
            emit log_named_uint("  bufferRewardsBps", br);
            emit log_named_uint("  buffer.deposits", IBuf(BUFFER).deposits(i));
            emit log_named_uint("  DEADZONE CR below", dead);
            try IVault(v.addr).sharePrice() returns (uint256 sp) {
                emit log_named_uint("  sharePrice", sp);
            } catch (bytes memory e) {
                emit log_named_string("  sharePrice", string.concat("REVERT ", vm.toString(e), "  <-- ORACLE STALE"));
            }
        }
    }

    /// The active LM holds DEPOSITOR but not REDEEMER: notifyDeposit works, redeem does not.
    function test_01_activeLM_cannot_redeem() public {
        assertEq(IPM(PM).liquidationManager(), LM_V2, "LM_V2 is the active manager");
        assertTrue(IBuf(BUFFER).hasAllRoles(LM_V2, 1), "LM_V2 has DEPOSITOR");
        assertFalse(IBuf(BUFFER).hasAllRoles(LM_V2, 2), "LM_V2 lacks REDEEMER");

        // notifyDeposit is reachable (DEPOSITOR_ROLE held)
        vm.prank(LM_V2);
        IBuf(BUFFER).notifyDeposit(0, 0);
        emit log("notifyDeposit(0,0) from active LM: OK");

        // redeem is NOT reachable
        vm.prank(LM_V2);
        vm.expectRevert(bytes4(0x82b42900)); // Unauthorized()
        IBuf(BUFFER).redeem(0, address(0xBEEF), 1);
        emit log("redeem(0,...,1) from active LM: reverted Unauthorized()");
    }

    /// No address at all can redeem -- including owner and the retired V1 manager.
    function test_02_nobody_can_redeem() public {
        address[4] memory who = [LM_V2, LM_V1, OWNER, IBuf(BUFFER).owner()];
        for (uint256 i = 0; i < who.length; i++) {
            vm.prank(who[i]);
            vm.expectRevert(bytes4(0x82b42900));
            IBuf(BUFFER).redeem(0, address(0xBEEF), 1);
            emit log_named_address("redeem reverts Unauthorized for", who[i]);
        }
    }
}

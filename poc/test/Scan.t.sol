// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "./Common.sol";

contract Scan is Test {
    function setUp() public { vm.createSelectFork(vm.rpcUrl("hyper")); }

    function _scan(uint8 vaultIdx, string memory file) internal {
        IPM.VaultData memory v = IPM(PM).getVault(vaultIdx);
        (uint256 lr,) = ILM(LM_V2).liquidationConfiguration(vaultIdx);
        uint256 dead = 1e18 + (v.MCR - 1e18) * lr / 1e18;
        uint256 price;
        try IVault(v.addr).sharePrice() returns (uint256 sp) { price = sp; }
        catch { emit log("  sharePrice REVERTS (oracle stale) -- vault cannot be liquidated at all"); }
        emit log_named_string("=== VAULT", vm.toString(vaultIdx));
        emit log_named_uint("  MCR", v.MCR);
        emit log_named_uint("  deadzone CR <", dead);
        emit log_named_uint("  sharePrice", price);
        emit log_named_uint("  buffer.deposits", IBuf(BUFFER).deposits(vaultIdx));
        uint256 n; uint256 totDebt;
        while (true) {
            string memory line = vm.readLine(file);
            if (bytes(line).length == 0) break;
            address o = vm.parseAddress(line);
            IPM.PositionData memory p = IPM(PM).getPosition(vaultIdx, o);
            if (p.debtSnapshot == 0) continue;
            n++; totDebt += p.debtSnapshot;
            uint256 cr = price == 0 ? 0 : p.collateralSnapshot * price / 1e18 * 1e18 / p.debtSnapshot;
            emit log_named_string("  pos", string.concat(
                vm.toString(o), "  coll=", vm.toString(p.collateralSnapshot),
                "  debt=", vm.toString(p.debtSnapshot), "  CR=", vm.toString(cr)));
        }
        vm.closeFile(file);
        emit log_named_uint("  live positions", n);
        emit log_named_uint("  sum debt", totDebt);
    }

    function test_scan_v3() public { _scan(3, "owners3.txt"); }
    function test_scan_v8() public { _scan(8, "owners8.txt"); }
    function test_scan_v0() public { _scan(0, "owners0.txt"); }
}

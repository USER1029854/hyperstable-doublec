// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;
import "forge-std/Test.sol";
import "./Common.sol";
interface IFeed { function fetchPrice() external view returns (uint256); }
contract Oracle8 is Test {
    function setUp() public { vm.createSelectFork(vm.rpcUrl("hyper")); }
    /// vault 8's feed aggregates two Pyth ids; the second is 4.8 days stale
    function test_v8_feed_is_stale() public {
        vm.expectRevert(bytes4(0x19abf40e)); // PythErrors.StalePrice()
        IFeed(0x4aF0B7fe63c2210295eEdBf237945f59aA69c0E9).fetchPrice();
    }
    /// therefore vault 8 (859.55 USH of live debt) cannot be liquidated at all today
    function test_v8_sharePrice_reverts_so_no_liquidation() public {
        vm.expectRevert(bytes4(0x19abf40e));
        IVault(0x4BaD651985DE0f35179489b153301cc372B28119).sharePrice();
        assertGt(IPM(PM).getVault(8).debtSnapshot, 0, "vault 8 carries live debt");
    }
    /// vault 6 likewise
    function test_v6_sharePrice_reverts() public {
        vm.expectRevert(bytes4(0x19abf40e));
        IVault(0x6C52459f551572f7e7b16d15bd3E17B8E40bad97).sharePrice();
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "./Common.sol";

interface IFeed { function fetchPrice() external view returns (uint256); }

/// Is the dead zone reachable by mechanical time alone (interest accrual),
/// with no collateral price movement at all?
contract DriftTest is Test {
    uint8 constant VAULT = 3;
    address constant BORROWER = 0x081942c75ff82341Ab9f71D5DF8B1309F6dDBC3e;
    address constant FEED = 0xd8d5f4a082D78c12f2405b9a6FC7b080BF019Af6;
    address vaultAddr;
    address constant STRAT = 0x424A449cAd8121f94feaB2607dDC2d7E66934BfB;

    function setUp() public {
        vm.createSelectFork(vm.rpcUrl("hyper"));
        vaultAddr = IPM(PM).getVault(VAULT).addr;
    }

    function _cr() internal view returns (uint256) {
        IPM.PositionData memory p = IPM(PM).getPosition(VAULT, BORROWER);
        if (p.debtSnapshot == 0) return type(uint256).max;
        return p.collateralSnapshot * IVault(vaultAddr).sharePrice() / 1e18 * 1e18 / p.debtSnapshot;
    }

    function test_interest_rate_and_drift() public {
        IPM.VaultData memory v0 = IPM(PM).getVault(VAULT);
        emit log_named_uint("MCR", v0.MCR);
        emit log_named_uint("interestIndex now", v0.interestIndex);
        emit log_named_uint("lastInterestIndexUpdate", v0.lastInterestIndexUpdate);
        emit log_named_uint("block.timestamp", block.timestamp);
        emit log_named_uint("vault debtSnapshot", v0.debtSnapshot);
        emit log_named_uint("borrower CR now", _cr());

        uint256 i0 = v0.interestIndex;
        // freeze the oracle so warping does not trip Pyth's staleness guard
        vm.mockCall(FEED, abi.encodeWithSignature("fetchPrice()"),
                    abi.encode(IFeed(FEED).fetchPrice()));
        vm.warp(block.timestamp + 365 days);
        vm.prank(STRAT); IPM(PM).accrueVaultDebt(VAULT);
        IPM.VaultData memory v1 = IPM(PM).getVault(VAULT);
        emit log_named_uint("interestIndex +1y", v1.interestIndex);
        emit log_named_uint("implied APR (1e18)", (v1.interestIndex * 1e18 / i0) - 1e18);
        emit log_named_uint("borrower CR +1y", _cr());
        emit log_named_uint("vault debt +1y", v1.debtSnapshot);
    }

    /// How far does pure interest carry a position that starts exactly at MCR?
    function test_drift_from_MCR_into_deadzone() public {
        IPM.VaultData memory v = IPM(PM).getVault(VAULT);
        (uint256 lr,) = ILM(LM_V2).liquidationConfiguration(VAULT);
        uint256 dead = 1e18 + (v.MCR - 1e18) * lr / 1e18;
        emit log_named_uint("MCR", v.MCR);
        emit log_named_uint("deadzone below", dead);
        // put the borrower exactly at MCR by pricing the oracle
        IPM.PositionData memory p = IPM(PM).getPosition(VAULT, BORROWER);
        uint256 k = IVault(vaultAddr).sharePrice() * 1e18 / IFeed(FEED).fetchPrice();
        uint256 wantShare = v.MCR * p.debtSnapshot / p.collateralSnapshot;
        vm.mockCall(FEED, abi.encodeWithSignature("fetchPrice()"), abi.encode(wantShare * 1e18 / k));
        emit log_named_uint("CR at t0", _cr());
        uint256 t0 = block.timestamp;
        for (uint256 y = 1; y <= 40; y++) {
            vm.warp(t0 + y * 365 days);
            vm.prank(STRAT); IPM(PM).accrueVaultDebt(VAULT);
            uint256 cr = _cr();
            if (y <= 5 || y % 10 == 0 || cr < dead) {
                emit log_named_string(string.concat("+", vm.toString(y), "y"),
                    string.concat("CR=", vm.toString(cr), cr < dead ? "  <-- IN DEAD ZONE" : ""));
            }
            if (cr < dead) break;
        }
    }
}

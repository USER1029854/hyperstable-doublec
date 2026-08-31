# Hyperstable CDP — verification of FIND-1

Target: Hyperstable CDP (`hyperstable-cdp`), HyperEVM / Hyperliquid L1, chainId 999.
Pinned head: block **44,649,615** (2026-08-31). All live figures re-read at head.
Fork PoC: `poc/` (foundry 1.5.1, `forge test`, 16/16 passing).

**Verdict on FIND-1: CONFIRMED — and upgraded from `UNPROVEN` to `PROVEN`.**
The mechanism is real, reachable, and now demonstrated end-to-end on a fork against a
real live borrower. Three of the original report's supporting claims are wrong or
incomplete; they are corrected below and they make the defect *broader*, not narrower.

**But the severity is Medium, not High or Critical, and the "16,877 USH" figure is not an
attacker's profit.** It is ~$16.9k, it is the protocol's entire debt, and it is the ceiling
on *bad debt*, not a take. An attacker's own gain is `debt − abandoned collateral`, which
is **negative** at the CR where the defect first bites and requires fronting ~1.3x the debt
in unrecoverable collateral. See "Economics" under FIND-1. The finding stands on a broken
solvency invariant, not on exploit profitability.

---

## FIND-1 [PROVEN] `LiquidationBuffer.redeem()` is unreachable by every caller, so any
## position that falls below `CR = 1e18 + (MCR−1e18)·liquidatorRewardBps` can never be liquidated

Severity: **Medium.** Confidence: high (fork PoC + complete event reconstruction).
Funds at risk: **16,877.30 USH ≈ $16.9k** — the entire outstanding debt of the protocol,
which is the *ceiling on protocol bad debt*, **not** an attacker's take. See
"Economics" below: the attacker's own gain is the shortfall `debt − abandoned collateral`,
which is *negative* at the point the defect first bites. Severity here is driven by the
broken solvency invariant, not by exploit profitability, and it scales with TVL: at ~$17k
of debt this is Medium; the identical code at $17M would be Critical.

### The defect

`LiquidationManagerV2._liquidate()` takes a shortfall branch and calls the buffer:

- `audit/evidence/deployment/0x401E28035ECF5976Db0Fa5b657cbB12B160296Dc/src/src/core/LiquidationManagerV2.sol:147-157`
  ```solidity
  if (missingShares > 0) {
      uint256 inBuffer = buffer.deposits(_index);
      if (inBuffer > 0) {
          uint256 toRedeem = inBuffer > missingShares ? missingShares : inBuffer;
          values.liquidated += buffer.redeem(_index, _liquidator, toRedeem);   // <-- line 153
          missingShares -= toRedeem;
      }
  }
  ```
- `audit/evidence/deployment/0x35b2200Ca9F7298Ad3BE73Bd1cbfCc20c7886578/src/src/core/LiquidationBuffer.sol:73`
  ```solidity
  function redeem(uint8 _vault, address _to, uint256 _amount) external onlyRoles(REDEEMER_ROLE) returns (uint256)
  ```

`REDEEMER_ROLE` (= `_ROLE_1` = bit `2`) is held by **no address, and never has been**.
Because the EVM transaction is the atomic unit, the revert unwinds the entire liquidation:
the debt is not repaid, no collateral is seized, and the position survives untouched.

### Why "no address, ever" (complete set reconstruction, not a sample)

`LiquidationBuffer` inherits Solady `OwnableRoles`. Roles can only be written by
`grantRoles`/`revokeRoles`/`renounceRoles`/`_setRoles`, **all** of which emit
`RolesUpdated(address indexed user, uint256 indexed roles)`
(`topic0 = 0x715ad5ce61fc9595c7b415289d59cf203f23a94fa06f04af7e489a0a76e1fe26`).
The contract body calls no role-granting internal (`grep` shows only `_initializeOwner`
in the constructor), so the event log is the complete history.

Full-range query from the buffer's creation block 3,724,675 to head returns exactly
**two** events, both `roles = 1` (`audit/evidence/deployment/buffer-RolesUpdated-events.json`):

| block | address | roles granted |
|---|---|---|
| 3,724,768 | `0x8967034f…CfD114` (LiquidationManager V1) | `1` = DEPOSITOR |
| 8,986,548 | `0x401E2803…0296Dc` (LiquidationManagerV2, active) | `1` = DEPOSITOR |

Live `rolesOf` at head confirms (`audit/evidence/deployment/role-state-head.txt`):
LM V2 = `1`, LM V1 = `1`, owner = `0`, PositionManager = `0`.

There is **no owner bypass**: `redeem` uses `onlyRoles`, whose `_checkRoles` tests only
`rolesOf(caller) & roles != 0` — it never consults `owner()`
(`…/0x35b2200…/src/node_modules/solady/src/auth/OwnableRoles.sol:98-110`, vs. the
`onlyOwnerOrRoles` / `onlyRolesOrOwner` variants at `:261` and `:268` that the code did not use).
Fork test `Recon.test_02_nobody_can_redeem` confirms LM V2, LM V1 and the owner all
revert `Unauthorized()` (`0x82b42900`).

### The trigger condition is a precise CR threshold, and it is above 100%

From `_getLiquidationValues` (`LiquidationManagerV2.sol:204-215`), with
`equivalentCollateral = debtToRepay/sharePrice` and
`liquidatedCollateral = collateralSnapshot·debtToRepay/debtSnapshot`, the `debtToRepay`
factor cancels on both sides of `liquidatedCollateral < requiredCollateral`, giving:

> **`missingShares > 0`  ⟺  `CR < 1e18 + (MCR − 1e18)·liquidatorRewardBps`**

Two consequences the original report missed:

1. **A liquidator cannot dodge it by liquidating a smaller amount** — the condition is
   independent of `_debtToRepay`. Partial liquidation is not a workaround.
2. **The threshold sits above 100%.** With the live `liquidatorRewardBps = 0.25e18` on
   every vault, the dead zone is `CR < 107.5%` (MCR 1.3), `CR < 115%` (vault 6, MCR 1.6)
   and `CR < 102.5%` (vault 8, MCR 1.1). Positions in e.g. `[100%, 107.5%]` are **still
   fully solvent** — the collateral would repay the debt in full — yet the protocol is
   barred from seizing any of it.

The dead zone is **absorbing**: once inside, CR only falls further, and the position can
never be liquidated again. The loss is therefore not the shortfall but the **entire
position's debt**, since no collateral at all can be taken.

### Scope: every live vault

All 10 live vaults have `buffer.deposits > 0` at head, so all satisfy the `inBuffer > 0`
arming condition (`audit/evidence/deployment/final-head-state.txt`). Vaults 4, 6 and 7
hold exactly **1 wei** — rounding dust left by `notifyDeposit` when vault debt is 0 — which
carries no protective value but arms the brick just as effectively, because the guard is
`inBuffer > 0`.

Vaults carrying debt today: 0 (4,885.13), 1 (11.90), 2 (636.05), 3 (10,484.67), 8 (859.55)
= **16,877.302750462683647 USH**, which is 100% of protocol debt.

### Fork PoC (`poc/test/BufferRedeem.t.sol`, all passing)

Fork at head; real live borrower `0x081942c75ff82341Ab9f71D5DF8B1309F6dDBC3e` on vault 3
(10,457.36 USH debt, 165.50 wstHYPE collateral, **CR 133.8%** at head). The collateral
price is moved by mocking the vault's Pyth feed `fetchPrice()` — a market move, which has
no defender and which the protocol cannot prevent.

| test | state | result |
|---|---|---|
| `test_A_works_above_deadzone` | CR 119.76% | **liquidation succeeds**, `missingShares=0`, liquidator receives 148.55 wstHYPE |
| `test_B_reverts_below_deadzone` | CR 105.0% (collateral still > debt) | **reverts `Unauthorized()`**; debt survives in full |
| `test_C_succeeds_once_REDEEMER_granted` | CR 105.0%, `grantRoles(LM_V2, 2)` and nothing else | **succeeds**; `missingShares=4.277`, buffer 156.123 → 151.846 shares, liquidator receives 169.78 wstHYPE |
| `test_D_boundary_sweep` | CR 129% → 95% | OK down to CR 108%; `0x82b42900` from CR 107.55% downward |

`test_C` is the causal proof: identical fork state, identical call, the **only** difference
is the role bit — and the buffer then absorbs exactly the shortfall it was built to absorb.

### Economics — what an attacker actually nets (this is NOT a $16.9k take)

The borrower never *takes* the collateral: it stays locked in the position, and
`withdraw` requires `CR >= MCR`, so it cannot be pulled out. The only gain is not
repaying, so **profit = debt − abandoned collateral**, realised solely by defaulting.

For the largest live position (vault 3, 10,457.36 USH debt, 165.50 wstHYPE at $84.56 =
$13,994 collateral, CR 133.8% at head):

| CR | wstHYPE move from head | collateral | walk-away P&L |
|---|---|---|---|
| 130.0% (liquidation opens) | −2.9%  | $13,595 | **−$3,137** — repay instead |
| 107.5% (**dead zone opens**) | −19.7% | $11,242 | **−$784** — still repay instead |
| 100.0% | −25.3% | $10,457 | **$0** — breakeven |
| 90.0%  | −32.7% | $9,412  | **+$1,046** |
| 75.0%  | −44.0% | $7,843  | **+$2,614** |
| 50.0%  | −62.6% | $5,229  | **+$5,229** |

Three consequences for how this should be graded:

1. **At the moment the defect bites, defaulting is still a $784 loss.** Profit begins only
   below CR 100% — a further 5.6 points, i.e. a 25.3% total collateral decline.
2. **Capital required is ~1.3x the debt, unrecoverable.** To net $1,046 in a 33% crash the
   borrower must have fronted $13,994 and abandoned $9,412 of it. Against this audit's
   economic gate — *"a large held stake for a trivial take is capital-inefficient
   yield-scraping, not a finding"* — the **attacker-profit framing largely fails.**
3. **No privilege and no setup are required.** Borrowing is permissionless, `liquidate()`
   is permissionless, and the buffer is already funded on all 10 vaults, so the branch is
   armed with no attacker action at all. The binding constraint is the market move, not access.

What the finding rests on is therefore **not** exploit profitability but the broken
invariant: *a position below MCR must be liquidatable*. It is false for every vault,
permanently, and only the buffer owner can repair it. The cost lands on USH holders as
bad debt that liquidation can no longer cap. Reported under the "value moved from users to
a beneficiary, even where the attacker's direct gain is small" clause — sized by funds at
risk, not by attacker profit.

The collateral price cannot be forced: the oracle is Pyth pull-based (off-chain aggregate),
not a spot AMM, so there is no flash-loan path to it. One bounded caveat: with a 3600 s
heartbeat, whoever submits the Pyth update may choose the least favourable price within the
last hour. That is an edge worth tightening, but it is ~1 hour of volatility against a
required 25% move, and I did not prove it exploitable.

### Beneficiary and reachability (honest characterisation)

There **is** a beneficiary, so this is not pure griefing: the borrower keeps borrowed USH
against collateral the protocol can no longer seize, and once CR < 100% that is a direct
transfer from USH holders to the borrower. Every borrower holds a free put option.

But the attacker **cannot trigger it on demand**, and the original report's step 2
("the position falls below MCR deeply enough") overstates attacker agency:

- Reaching the dead zone requires the collateral to fall ~19.6% from the largest live
  position's current CR of 133.8%, traversing the 26-point liquidatable band
  `[107.5%, 130%)` faster than any liquidator acts.
- I tested whether **patience alone** suffices, since mechanical time has no defender:
  it does not. Warping 40 years with `accrueVaultDebt` pranked from the interest-rate
  strategy leaves CR flat at 130.0% (`poc/test/Drift.t.sol::test_drift_from_MCR_into_deadzone`).
  Interest accrual on this deployment does not drive positions into the dead zone.

So: a confirmed structural defect that converts an ordinary market gap into permanent,
total bad debt — **contingent on a collateral price move**, not an on-demand drain.

### Minimal fix

```solidity
buffer.grantRoles(0x401E28035ECF5976Db0Fa5b657cbB12B160296Dc, 2 /* REDEEMER_ROLE */);
```
Owner is `0x47a2B186Da70d53319936477791d6723BFE9ECab`. Nothing needs revoking — no address
has ever held the role. Additionally, make `setLiquidationManager` move the buffer role
alongside the vault roles, and guard the branch so a failed backstop degrades to the
`take()` path instead of reverting the liquidation:

```solidity
if (inBuffer > 0) { try buffer.redeem(...) { ... } catch { /* fall through to take() */ } }
```

Regression test: force `missingShares > 0` while `buffer.deposits(vault) > 0` and assert
liquidation succeeds — i.e. `poc/test/BufferRedeem.t.sol::test_B` inverted.

### Evidence that would falsify this

- `rolesOf(LM) & 2 != 0` on the live buffer (it is `1`), or
- a `RolesUpdated` event granting bit 2 to any address (the full-range query returns none), or
- a reachable liquidation path that does not route through `LiquidationManagerV2`
  — the PositionManager's external surface (selectors recovered from the unverified
  implementation `0x18495d92…`, `audit/evidence/deployment/pm-impl-selectors.json`)
  is `deposit/withdraw/borrow/repay/initLiquidation/finishLiquidation/claimInterest` plus
  admin setters. **There is no redemption mechanism**, so liquidation is the only way to
  close a position.

---

## FIND-2 [PROVEN] Two vault price feeds are 4.8 days stale, freezing vault 8 entirely

Severity: **Low** (self-healing and permissionlessly fixable). Funds affected: 859.55 USH.

`Vault.sharePrice()` reverts `StalePrice()` (`0x19abf40e`) on vault 8
(`0x4BaD65…`, thBILL, 859.55 USH of live debt) and vault 6 (`0x6C5245…`, LHYPE, no debt).
`LiquidationManagerV2._getLiquidationValues` reads `sharePrice()` first
(`LiquidationManagerV2.sol:194`), so **no liquidation of any kind is possible on vault 8
today** — independently of FIND-1.

The trace (`audit/evidence/deployment/fork-tests/oracle8-trace.txt`) shows vault 8's feed
`0x4aF0B7fe…` aggregates **two** Pyth ids; the first returns fine, the second reverts:

| Pyth id | publishTime | age at head |
|---|---|---|
| `0xeaa020c6…` (thBILL) | 1788172215 | 526 s — fresh |
| `0x5b1bc5a5…` | 1787759670 | **413,071 s = 4.78 days** |
| `0x9e3cadc2…` (vault 6 / LHYPE) | 1787759670 | **413,071 s = 4.78 days** |

Both stale feeds share an identical publishTime, so a batch of feeds stopped being
published on HyperEVM at the same moment. The oracle's heartbeat is 3600 s
(storage slot 1 of `0x4aF0B7fe…` = `0xe10`).

Severity is Low because Pyth is a pull oracle: **anyone** can submit a price update and
unblock it without permission. But it is worth flagging that nobody has done so for
4.8 days, which is itself evidence that liquidation keeping is not being actively run —
and that directly raises the probability of the FIND-1 trigger, which depends on a
liquidatable position sitting in the healthy band with no liquidator acting.

---

## Corrections to the original FIND-1 write-up

1. **Root cause misdiagnosed as a rotation bug.** The report proposed to "revoke it from
   the retired liquidation manager in the same transaction." There is nothing to revoke:
   the retired V1 manager also holds only `roles = 1`, and `REDEEMER_ROLE` has never been
   granted to anyone. `LiquidationBuffer.redeem()` has been dead code since deployment at
   block 3,724,675. A team hunting a broken rotation would find nothing.
2. **Trigger condition never derived.** It is exactly `CR < 1e18 + (MCR−1e18)·liquidatorRewardBps`
   = 107.5% / 115% / 102.5% on live parameters — not a vague "deep shortfall". It is
   independent of `debtToRepay` (so partial liquidation cannot dodge it) and it sits
   *above* 100% (so solvent positions are trapped too).
3. **Scope understated.** All 10 live vaults are armed, not only the debt-bearing ones,
   and 1 wei of buffer dust is sufficient to arm the branch.
4. **The `UNPROVEN` blocker was surmountable.** The report cited a 1000-block
   `eth_getLogs` cap and a 10,000-transaction explorer limit. Etherscan V2's `logs`
   endpoint served the full range from deployment to head in one call (this is how both
   the role reconstruction and the vault-3 position set were obtained, the latter complete
   at 967 logs), and `rpc.purroofgroup.com` allows 100,000-block ranges. That was
   unfinished work, not an external blocker.
5. **Attacker agency overstated.** Step 2 of the report's attack theory is not
   attacker-controlled; the trigger is a market move. Stated plainly above.

## What I did not establish

- **PositionManager implementation `0x18495d92…` is unverified.** I recovered 39 of 41
  selectors from the bytecode; 2 remain unresolved (`0x49bdba1f`, `0xfc06e764`). Neither
  matches any redemption-style signature I tested, but I cannot rule out by name alone
  that one is an alternate value path. Its `initLiquidation`/`finishLiquidation`/borrow
  accounting was exercised only through the fork PoC, not read.
- **Vault 0's position set is incomplete** (Etherscan capped at 1000 logs → 258 owners,
  45 live positions summing 2,816.67 of the vault's 4,885.13 USH). Vault 3 and vault 8
  sets are complete. This affects only per-position enumeration, not the finding.
- ~~Vaults 4-9 are unverified.~~ **Resolved.** The explorer carries no verified source for
  vaults 4, 5, 6, 7, 8, 9, but their runtime bytecode binds to the verified `VaultV2` at
  vault 2: all are 6180 bytes and differ in **zero** code bytes over `[0, 6127)` once the
  20-byte `asset` immutable (4 sites, each matching that vault's live `asset()`) and the
  1-byte ERC4626 underlying-decimals immutable at offset 3395 are accounted for; the only
  other difference is the trailing solc metadata section
  (`audit/evidence/deployment/vault-bytecode-binding.txt`). Vault 0, verified as `Vault`,
  binds to the same code, so `Vault` and `VaultV2` compile to identical runtime. Vault 3
  (6706 bytes) is structurally different and independently verified as
  `WrappedStakedHypeVault`. **All 10 vaults are therefore covered by verified source.**
- **This covers on-chain logic only.** It says nothing about key custody, the off-chain
  interest-rate strategy that drives `accrueVaultDebt`, or the Pyth publisher set.

## Fleet

Sole deployment. `0x35b2200Ca9…` and `0x401E28035E…` hold no code on Ethereum, Arbitrum,
Base, Optimism, BSC or Polygon; only chainId 999 carries the system.

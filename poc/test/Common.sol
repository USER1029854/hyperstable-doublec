// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

address constant PM      = 0x8ADf2532c86aB123228D75Eb9DA5085DC3eAf5b9;
address constant LM_V2   = 0x401E28035ECF5976Db0Fa5b657cbB12B160296Dc;
address constant LM_V1   = 0x8967034f7030230748ff60479ea8452190CfD114;
address constant BUFFER  = 0x35b2200Ca9F7298Ad3BE73Bd1cbfCc20c7886578;
address constant USH     = 0x8fF0dd9f9C40a0d76eF1BcFAF5f98c1610c74Bd8;
address constant OWNER   = 0x47a2B186Da70d53319936477791d6723BFE9ECab;

interface IPM {
    struct VaultData {
        address addr; address asset; uint256 collateralSnapshot; uint256 debtSnapshot;
        uint256 MCR; uint256 interestIndex; uint256 lastInterestIndexUpdate;
        uint256 claimableInterest; uint256 debtCap; uint256 minDebt;
    }
    struct PositionData { address owner; uint256 collateralSnapshot; uint256 debtSnapshot; uint256 interestIndex; }
    function getVault(uint8) external view returns (VaultData memory);
    function getPosition(uint8, address) external view returns (PositionData memory);
    function liquidationManager() external view returns (address);
    function lastVaultIndex() external returns (uint8);
    function DEBT_TOKEN() external view returns (address);
    function accrueVaultDebt(uint8) external;
    function vaultDebt(uint8) external view returns (uint256);
}
interface IBuf {
    function deposits(uint8) external view returns (uint256);
    function claimableExcess(uint8) external view returns (uint256);
    function rolesOf(address) external view returns (uint256);
    function hasAllRoles(address,uint256) external view returns (bool);
    function owner() external view returns (address);
    function redeem(uint8,address,uint256) external returns (uint256);
    function notifyDeposit(uint8,uint256) external;
    function grantRoles(address,uint256) external payable;
    function DEPOSITOR_ROLE() external view returns (uint256);
    function REDEEMER_ROLE() external view returns (uint256);
}
interface ILM {
    struct LiquidationValues {
        uint256 debtToRepay; uint256 CR; uint256 sharePrice; uint256 bufferSurplus;
        uint256 userSurplus; uint256 missingShares; uint256 sharesToLiquidate;
        uint256 sharesToRedeem; uint256 liquidated;
    }
    function liquidate(uint8,address,uint256) external returns (LiquidationValues memory);
    function liquidationConfiguration(uint8) external view returns (uint256,uint256);
    function positionManager() external view returns (address);
    function liquidationBuffer() external view returns (address);
}
interface IVault {
    function sharePrice() external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function balanceOf(address) external view returns (uint256);
    function convertToAssets(uint256) external view returns (uint256);
    function asset() external view returns (address);
    function decimals() external view returns (uint8);
}
interface IERC20m {
    function balanceOf(address) external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function decimals() external view returns (uint8);
    function symbol() external view returns (string memory);
}

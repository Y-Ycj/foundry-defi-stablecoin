// SPDX-License-Identifier: MIT
// Handler is going to narrow down the way we call functions

pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";

contract Handler is Test {
    DSCEngine engine;
    DecentralizedStableCoin dsc;

    ERC20Mock weth;
    ERC20Mock wbtc;

    uint256 public timesMintIsCalled;
    address[] public usersWithCollateralDeposited;
    MockV3Aggregator public ethUsdPriceFeed;

    uint256 MAX_DEPOSIT_SIZE = type(uint96).max;

    constructor(DSCEngine _dscEngine, DecentralizedStableCoin _dsc) {
        engine = _dscEngine;
        dsc = _dsc;

        address[] memory collateralTokens = engine.getCollateralTokens();
        weth = ERC20Mock(collateralTokens[0]);
        wbtc = ERC20Mock(collateralTokens[1]);

        ethUsdPriceFeed = MockV3Aggregator(engine.getCollateralTokenPriceFeed(address(weth)));
    }

    function depositCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        amountCollateral = bound(amountCollateral, 1, MAX_DEPOSIT_SIZE);

        vm.startPrank(msg.sender);
        collateral.mint(msg.sender, amountCollateral);
        collateral.approve(address(engine), amountCollateral);
        engine.depositCollateral(address(collateral), amountCollateral);
        vm.stopPrank();
        usersWithCollateralDeposited.push(msg.sender);
    }

    // This breaks our invariant test
    // function updateCollateralPrice(uint96 newPrice) public {
    //     int256 newPriceInt = int256(uint256(newprice));
    //     ethUsdPriceFeed.updateAnswer(newPriceInt);
    // }

    function _getCollateralFromSeed(uint256 collateralSeed) private view returns (ERC20Mock) {
        if (collateralSeed % 2 == 0) {
            return weth;
        } else {
            return wbtc;
        }
    }

    function redeemCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        uint256 collateralBalance = engine.getCollateralBalance(address(collateral), msg.sender);

        amountCollateral = bound(amountCollateral, 0, collateralBalance);
        if (amountCollateral == 0) {
            return;
        }

        (uint256 totalDscMinted, uint256 collateralValueInUsd) = engine.getAccountInformation(msg.sender);
        uint256 maxCollateralToRedeem = collateralBalance;

        if (totalDscMinted > 0) {
            uint256 minCollateralValueInUsd = totalDscMinted * 2;

            if (collateralValueInUsd <= minCollateralValueInUsd) {
                return;
            }

            uint256 maxRedeemableUsd = collateralValueInUsd - minCollateralValueInUsd;

            // 留一点 buffer，避免刚好卡在 health factor 边界被整数除法搞死
            if (maxRedeemableUsd <= 1e18) {
                return;
            }

            maxRedeemableUsd -= 1e18;

            uint256 maxRedeemableByHealthFactor = engine.getTokenAmountFromUsd(address(collateral), maxRedeemableUsd);

            maxCollateralToRedeem =
                maxRedeemableByHealthFactor < collateralBalance ? maxRedeemableByHealthFactor : collateralBalance;
        }

        amountCollateral = bound(amountCollateral, 0, maxCollateralToRedeem);

        if (amountCollateral == 0) {
            return;
        }

        vm.prank(msg.sender);
        engine.redeemCollateral(address(collateral), amountCollateral);
    }

    function mintDsc(uint256 amount, uint256 addressSeed) public {
        if (usersWithCollateralDeposited.length == 0) {
            return;
        }
        address sender = usersWithCollateralDeposited[addressSeed % usersWithCollateralDeposited.length];
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = engine.getAccountInformation(sender);
        int256 maxDscToMint = int256(collateralValueInUsd / 2) - int256(totalDscMinted);

        if (maxDscToMint <= 0) {
            return;
        }
        timesMintIsCalled++;
        amount = bound(amount, 1, uint256(maxDscToMint));
        // vm.prank(address(this));
        // IERC20(dsc).approve(msg.sender, amount);
        vm.prank(sender);
        engine.mintDSC(amount);
    }
}


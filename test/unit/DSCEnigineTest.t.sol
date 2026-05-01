// SPDX-License-Identifier: MIT

pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract DSCEngineTest is Test {
    DeployDSC deployer;
    DecentralizedStableCoin dsc;
    DSCEngine engine;
    HelperConfig config;
    address ethUsdPriceFeed;
    address btcUsdPriceFeed;
    address weth;
    address wbtc;

    address USER = makeAddr("user");
    address LIQUIDATOR = makeAddr("liquidator");
    uint256 public constant AMOUNT_COLLATERAL = 10 ether;
    uint256 public constant STARTING_ERC20_BALANCE = 10 ether;
    uint256 public constant DSC_MINT_AMOUNT = 100 ether;
    uint256 public constant LIQUIDATION_AMOUT = 20 ether;

    function setUp() external {
        deployer = new DeployDSC();
        (dsc, engine, config) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth, wbtc,) = config.activeNetworkConfig();

        ERC20Mock(weth).mint(USER, STARTING_ERC20_BALANCE);
    }

    ////////////////////////////
    //Constructor Test       ///
    ////////////////////////////

    address[] public tokenAddresses;
    address[] public priceFeedAddresses;

    modifier depositedCollateral() {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
        _;
    }

    modifier mintedDsc() {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateralAndMintDSC(weth, AMOUNT_COLLATERAL, DSC_MINT_AMOUNT);
        vm.stopPrank();
        _;
    }

    function testRevertIfTokenLengthDoesntMatchPriceFeed() public {
        tokenAddresses.push(weth);
        priceFeedAddresses.push(ethUsdPriceFeed);
        priceFeedAddresses.push(btcUsdPriceFeed);

        vm.expectRevert(DSCEngine.DSCEngine__TokenAddressesAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(tokenAddresses, priceFeedAddresses, address(dsc));
    }

    /////////////////
    //Price Test  ///
    /////////////////
    function testGetUsdValue() public view {
        uint256 ethAmount = 15e18;
        //15e18 * 2000/ETH = 30000e18;
        uint256 expectedUsd = 30000e18;
        uint256 actualUsd = engine.getUsdValue(weth, ethAmount);

        assertEq(actualUsd, expectedUsd);
    }

    function testGetTokenAmountFromUsd() public view {
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;
        uint256 actualWeth = engine.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedWeth, actualWeth);
    }

    ///////////////////////////////
    //Deposite Collateral Test  ///
    ///////////////////////////////

    function testDepositeCollateralWithZeroAmount() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.depositCollateral(weth, 0);
        vm.stopPrank();
    }

    function testRevertsWithUnprovedCollateral() public {
        ERC20Mock ranToken = new ERC20Mock();
        ranToken.mint(USER, AMOUNT_COLLATERAL);
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NotAllowedToken.selector);
        engine.depositCollateral(address(ranToken), AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    function testCanDepositedCollateralAndGetAccountInfo() public depositedCollateral {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = engine.getAccountInformation(USER);

        uint256 expectedTotalMinted = 0;
        uint256 expectedCollateralAmount = engine.getTokenAmountFromUsd(weth, collateralValueInUsd);

        assertEq(expectedTotalMinted, totalDscMinted);
        assertEq(expectedCollateralAmount, AMOUNT_COLLATERAL);
    }

    function testMintDscWithZeroAmount() public depositedCollateral {
        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.mintDSC(0);
    }

    function testCanDepositedCollateralAndMintDsc() public depositedCollateral {
        vm.prank(USER);
        engine.mintDSC(DSC_MINT_AMOUNT);
        (uint256 totalDscMinted,) = engine.getAccountInformation(USER);
        uint256 expectedTotalMinted = DSC_MINT_AMOUNT;
        assertEq(expectedTotalMinted, totalDscMinted);
    }

    function testDepositCollateralAndMintDsc() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateralAndMintDSC(weth, AMOUNT_COLLATERAL, DSC_MINT_AMOUNT);
        vm.stopPrank();
        (uint256 totalDscMinted,) = engine.getAccountInformation(USER);
        uint256 expectedTotalMinted = DSC_MINT_AMOUNT;
        assertEq(expectedTotalMinted, totalDscMinted);
    }

    function testRevertsHealthFactorIsBroken() public depositedCollateral {
        vm.prank(USER);
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__BreaksHealthFactor.selector, 1e17));
        engine.mintDSC(100000 ether);
    }

    function testBurnDscWithZeroAmount() public mintedDsc {
        vm.startPrank(USER);
        ERC20Mock(address(dsc)).approve(address(engine), DSC_MINT_AMOUNT);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.redeemCollateral(weth, 0);
        vm.stopPrank();
    }

    function testBurnDsc() public mintedDsc {
        vm.startPrank(USER);
        ERC20Mock(address(dsc)).approve(address(engine), DSC_MINT_AMOUNT);
        engine.burnDSC(DSC_MINT_AMOUNT);
        vm.stopPrank();
        (uint256 actualTotalMinted,) = engine.getAccountInformation(USER);
        uint256 expectedTotalMinted = 0;
        assertEq(expectedTotalMinted, actualTotalMinted);
    }

    function testRedeemCollateralWithZeroAmount() public depositedCollateral {
        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.redeemCollateral(weth, 0);
    }

    function testRedeemCollateral() public depositedCollateral {
        vm.prank(USER);
        engine.redeemCollateral(weth, AMOUNT_COLLATERAL);
        (uint256 actualCollateralValueInUsd,) = engine.getAccountInformation(USER);
        uint256 expectedCollateralValueInUsd = 0;
        assertEq(expectedCollateralValueInUsd, actualCollateralValueInUsd);
    }

    function testRevertIfRedeemCollateralBresksHealthFactor() public mintedDsc {
        vm.prank(USER);
        //collateral = 10 ether * 2000$ = 20000$
        //20000 * 50 / 100 = 10000$
        //10000 * 1e18 /100000= 1e17
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__BreaksHealthFactor.selector, 0));
        engine.redeemCollateral(weth, AMOUNT_COLLATERAL);
    }

    function testRedeemCollateralAndEmit() public depositedCollateral {
        vm.prank(USER);
        vm.expectEmit(true, true, true, true);
        emit DSCEngine.CollateralRedeemed(USER, USER, weth, AMOUNT_COLLATERAL);
        engine.redeemCollateral(weth, AMOUNT_COLLATERAL);
    }

    function testDepositedCollateralAndEmit() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        vm.expectEmit(true, true, true, false);
        emit DSCEngine.CollateralDeposited(USER, weth, AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    function testRedeemCollateralAndBurnDsc() public mintedDsc {
        vm.startPrank(USER);
        ERC20Mock(address(dsc)).approve(address(engine), DSC_MINT_AMOUNT);
        engine.redeemCollateralForDSC(weth, AMOUNT_COLLATERAL, DSC_MINT_AMOUNT);
        vm.stopPrank();
        uint256 expectedCollateralValueInUsd = 0;
        uint256 expectedMintedDsc = 0;
        (uint256 actualMintedDsc, uint256 actualCollateralValueInUsd) = engine.getAccountInformation(USER);
        assertEq(expectedCollateralValueInUsd, actualCollateralValueInUsd);
        assertEq(expectedMintedDsc, actualMintedDsc);
    }

    function testRevertLiquidateIfHealthFactorIsOk() public mintedDsc {
        vm.prank(LIQUIDATOR);
        vm.expectRevert(DSCEngine.DSCEngine__HealthFactorOk.selector);
        engine.liquidate(weth, USER, AMOUNT_COLLATERAL);
    }

    function testLiquidate() public depositedCollateral {
        uint256 debtToCover = 1000 ether;
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), 10000 ether);
        engine.mintDSC(10000 ether);
        vm.stopPrank();

        MockV3Aggregator(ethUsdPriceFeed).updateAnswer(1800e8);
        uint256 userCollateralBefore = engine.getCollateralBalance(weth, USER);
        uint256 tokenAmountFromDebtCovered = engine.getTokenAmountFromUsd(weth, debtToCover);
        uint256 expectedTotalCollateralToLiquidate = tokenAmountFromDebtCovered * 110 / 100;

        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATION_AMOUT);
        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATION_AMOUT);
        engine.depositCollateralAndMintDSC(weth, LIQUIDATION_AMOUT, debtToCover);
        ERC20Mock(address(dsc)).approve(address(engine), debtToCover);
        engine.liquidate(weth, USER, debtToCover);
        vm.stopPrank();
        uint256 userCollateralAfter = engine.getCollateralBalance(weth, USER);

        assertEq(userCollateralBefore - expectedTotalCollateralToLiquidate, userCollateralAfter);
    }

    function testRevertIfHealthFactorNotImproveInLiquidate() public depositedCollateral {
        uint256 debtToCover = 1000 ether;
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), 10000 ether);
        engine.mintDSC(10000 ether);
        vm.stopPrank();
        MockV3Aggregator(ethUsdPriceFeed).updateAnswer(1000e8);
        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATION_AMOUT);
        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATION_AMOUT);
        engine.depositCollateralAndMintDSC(weth, LIQUIDATION_AMOUT, debtToCover);
        ERC20Mock(address(dsc)).approve(address(engine), debtToCover);
        vm.expectRevert(DSCEngine.DSCEngine__HealthFactorNotImprove.selector);
        engine.liquidate(weth, USER, debtToCover);
        vm.stopPrank();
    }

    function testGetCollateralBalance() public depositedCollateral {
        uint256 collateralBalance = engine.getCollateralBalance(weth, USER);
        assertEq(AMOUNT_COLLATERAL, collateralBalance);
    }

    function testGetAccountCollateralValue() public depositedCollateral {
        ERC20Mock(wbtc).mint(USER, STARTING_ERC20_BALANCE);
        vm.startPrank(USER);
        ERC20Mock(wbtc).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateral(wbtc, AMOUNT_COLLATERAL);
        vm.stopPrank();
        uint256 expectedValue = 30000 ether;
        uint256 actualValue = engine.getAccountCollateralValue(USER);
        assertEq(expectedValue, actualValue);
    }

    function testGetHealthFactor() public mintedDsc {
        uint256 expectedHealthFactor = 10000 / 100 * 1e18;
        vm.prank(USER);
        uint256 actualHealthFactor = engine.getHealthFactor();
        assertEq(expectedHealthFactor, actualHealthFactor);
    }

    function testRevertIfTransferFromFailsOnDeposit() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);

        vm.mockCall(
            weth,
            abi.encodeWithSelector(IERC20.transferFrom.selector, USER, address(engine), AMOUNT_COLLATERAL),
            abi.encode(false)
        );

        vm.expectRevert(DSCEngine.DSCEngine__TransferFailed.selector);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    function testRevertIfTransferFailsOnRedeem() public depositedCollateral {
        vm.startPrank(USER);

        vm.mockCall(weth, abi.encodeWithSelector(IERC20.transfer.selector, USER, AMOUNT_COLLATERAL), abi.encode(false));

        vm.expectRevert(DSCEngine.DSCEngine__TransferFailed.selector);
        engine.redeemCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    function testRevertIfMintFails() public depositedCollateral {
        vm.startPrank(USER);

        vm.mockCall(address(dsc), abi.encodeWithSelector(dsc.mint.selector, USER, DSC_MINT_AMOUNT), abi.encode(false));

        vm.expectRevert(DSCEngine.DSCEngine__MintFailed.selector);
        engine.mintDSC(DSC_MINT_AMOUNT);
        vm.stopPrank();
    }
}

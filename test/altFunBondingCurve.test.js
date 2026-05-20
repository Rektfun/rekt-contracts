const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("AltFunBondingCurvePricingModel", function () {
  async function deployUupsProxy(name, initArgs = []) {
    const Factory = await ethers.getContractFactory(name);
    const implementation = await Factory.deploy();
    const Proxy = await ethers.getContractFactory("RektERC1967Proxy");
    const proxy = await Proxy.deploy(
      await implementation.getAddress(),
      Factory.interface.encodeFunctionData("initialize", initArgs)
    );
    return ethers.getContractAt(name, await proxy.getAddress());
  }

  async function deployFixture(options = {}) {
    const [owner, creator, trader] = await ethers.getSigners();

    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const usdc = await MockERC20.deploy("USD Coin", "USDC", 6);

    const MockBounceLT = await ethers.getContractFactory("MockBounceLeveragedToken");
    const leverageToken = await MockBounceLT.deploy(await usdc.getAddress());

    const Adapter = await ethers.getContractFactory("MockLeverageTokenAdapter");
    const adapter = await Adapter.deploy(await usdc.getAddress());

    const Pricing = await ethers.getContractFactory("AltFunBondingCurvePricingModel");
    const pricing = await Pricing.deploy(owner.address);

    const feeVault = await deployUupsProxy("RektFeeVault", [owner.address, await usdc.getAddress()]);

    const lpLock = await deployUupsProxy("RektLPLock", [owner.address]);

    const Pair = await ethers.getContractFactory("RektPair");
    const pairImplementation = await Pair.deploy();

    const Factory = await ethers.getContractFactory("RektFactory");
    const factory = await Factory.deploy(
      await usdc.getAddress(),
      await adapter.getAddress(),
      await pricing.getAddress(),
      await feeVault.getAddress(),
      await lpLock.getAddress(),
      await pairImplementation.getAddress(),
      owner.address,
      ethers.ZeroAddress
    );

    const MockFactory = await ethers.getContractFactory("MockHyperSwapV2Factory");
    const hyperswapFactory = await MockFactory.deploy();
    const MockRouter = await ethers.getContractFactory("MockHyperSwapV2Router");
    const router = await MockRouter.deploy(await hyperswapFactory.getAddress());

    await lpLock.setRegistrar(await factory.getAddress());
    await feeVault.setRegistrar(await factory.getAddress());
    await pricing.setConfigurator(await factory.getAddress(), true);
    await factory.setGraduationRouter(await router.getAddress());
    await factory.setCreatorRouterAllowed(creator.address, true);
    await factory.setLeverageTokenAllowed(await leverageToken.getAddress(), true);
    if (options.curveSupply || options.graduationSupply || options.graduationUsdcValue) {
      await factory.setCurveConfig(
        ethers.parseUnits(options.virtualLiquidityUsdc || "3000", 6),
        options.curveSupply || ethers.parseEther("1000000000"),
        options.graduationSupply || ethers.parseEther("250000000"),
        ethers.parseUnits(options.graduationUsdcValue || "9000", 6)
      );
    }

    const createTx = await factory
      .connect(creator)
      .createMarket("Rekt HYPE", "rHYPE", "ipfs://metadata", await leverageToken.getAddress());
    const receipt = await createTx.wait();
    const event = receipt.logs
      .map((log) => {
        try {
          return factory.interface.parseLog(log);
        } catch {
          return null;
        }
      })
      .find((log) => log && log.name === "MarketCreated");

    const pair = await ethers.getContractAt("RektPair", event.args.pair);
    const token = await ethers.getContractAt("RektToken", event.args.token);

    await pair.setFeeConfig(await feeVault.getAddress(), 0, 0, 0);
    await pair.setTradingRouter(trader.address);
    await ethers.provider.send("hardhat_mine", ["0x4"]);

    await usdc.mint(trader.address, ethers.parseUnits("20000", 6));
    await usdc.connect(trader).approve(await pair.getAddress(), ethers.MaxUint256);

    return {
      owner,
      creator,
      trader,
      usdc,
      leverageToken,
      adapter,
      pricing,
      feeVault,
      lpLock,
      pairImplementation,
      factory,
      hyperswapFactory,
      router,
      pair,
      token
    };
  }

  it("prices buys with the alt.fun-style constant product curve", async function () {
    const { trader, pair, token, pricing } = await deployFixture();

    await pair.connect(trader).buy(ethers.parseUnits("100", 6), 0, 0);

    const state = await pricing.pairState(await pair.getAddress());
    const expectedCurveSupply = (ethers.parseEther("1000000000") * ethers.parseEther("3000")) /
      ethers.parseEther("3100");
    expect(state.curveSupply).to.equal(expectedCurveSupply);
    expect(await token.balanceOf(trader.address)).to.equal(ethers.parseEther("1000000000") - expectedCurveSupply);
  });

  it("uses the Alt-style 9000 USDC current-LT-value graduation threshold by default", async function () {
    const { pair, pricing } = await deployFixture();

    const state = await pricing.pairState(await pair.getAddress());
    expect(state.graduationUsdcValue).to.equal(ethers.parseUnits("9000", 6));
  });

  it("returns leverage token on sell and restores curve state", async function () {
    const { trader, usdc, pair, token, pricing } = await deployFixture();

    await pair.connect(trader).buy(ethers.parseUnits("100", 6), 0, 0);
    const balance = await token.balanceOf(trader.address);
    await pair.connect(trader).sell(balance, 0);

    const state = await pricing.pairState(await pair.getAddress());
    expect(state.curveSupply).to.equal(ethers.parseEther("1000000000"));
    expect(state.actualLtReserve).to.equal(0);
    expect(await usdc.balanceOf(trader.address)).to.equal(ethers.parseUnits("20000", 6));
  });

  it("keeps sells correct when a future rule uses a custom curve supply", async function () {
    const customCurveSupply = ethers.parseEther("500000000");
    const { trader, usdc, pair, token, pricing } = await deployFixture({
      curveSupply: customCurveSupply,
      graduationSupply: ethers.parseEther("125000000")
    });

    await pair.connect(trader).buy(ethers.parseUnits("100", 6), 0, 0);
    const balance = await token.balanceOf(trader.address);
    await pair.connect(trader).sell(balance, 0);

    const state = await pricing.pairState(await pair.getAddress());
    expect(state.curveSupply).to.equal(customCurveSupply);
    expect(state.actualLtReserve).to.equal(0);
    expect(await usdc.balanceOf(trader.address)).to.equal(ethers.parseUnits("20000", 6));
  });

  it("caps the closing buy at the nearer USD graduation threshold", async function () {
    const { trader, usdc, pair, token, pricing } = await deployFixture();

    const maxBuy = await pricing.maxBuyLeverageTokenIn(await pair.getAddress());
    expect(maxBuy).to.equal(ethers.parseEther("9000"));

    const balanceBefore = await usdc.balanceOf(trader.address);
    await pair.connect(trader).buy(ethers.parseUnits("9100", 6), 0, 0);

    const state = await pricing.pairState(await pair.getAddress());
    expect(state.curveSupply).to.equal(ethers.parseEther("250000000"));
    expect(await pair.tradingEnabled()).to.equal(false);
    expect(await token.balanceOf(trader.address)).to.equal(ethers.parseEther("750000000"));
    expect(await usdc.balanceOf(trader.address)).to.equal(balanceBefore - ethers.parseUnits("9000", 6));
  });

  it("graduates when the held leverage token value appreciates above the USDC threshold", async function () {
    const { trader, adapter, pair, token, pricing } = await deployFixture();

    await pair.connect(trader).buy(ethers.parseUnits("100", 6), 0, 0);

    expect(await pair.canGraduate()).to.equal(false);
    await adapter.setUsdcPerLt(ethers.parseUnits("100", 6));
    expect(await pricing.graduationReserveValue(await pair.getAddress())).to.be.gt(ethers.parseUnits("9000", 6));
    expect(await pair.canGraduate()).to.equal(true);

    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await pair.triggerGraduation();
    await pair.finalizeGraduation(0, 0, deadline);

    expect(await pair.graduated()).to.equal(true);
    expect(await token.totalSupply()).to.be.lt(ethers.parseEther("1000000000"));
    expect(await token.totalSupply()).to.be.gt(ethers.parseEther("60000000"));
    expect(await pair.leverageTokenReserve()).to.equal(0);
  });

  it("can graduate before the curve reaches the 250M floor when LT value reaches 9000 USDC", async function () {
    const { trader, adapter, pair, pricing } = await deployFixture();

    await pair.connect(trader).buy(ethers.parseUnits("100", 6), 0, 0);
    await adapter.setUsdcPerLt(ethers.parseUnits("90", 6));

    const state = await pricing.pairState(await pair.getAddress());
    expect(await pair.canGraduate()).to.equal(true);
    expect(state.curveSupply).to.be.gt(ethers.parseEther("250000000"));
  });

  it("graduates by seeding LT liquidity and locking the LP", async function () {
    const { trader, leverageToken, lpLock, pair, token, pricing, router } = await deployFixture();

    const maxBuy = await pricing.maxBuyLeverageTokenIn(await pair.getAddress());
    await expect(pair.connect(trader).buy(maxBuy / 10n ** 12n, 0, 0))
      .to.emit(pair, "GraduationStarted");

    expect(await pair.tradingEnabled()).to.equal(false);
    expect(await pair.graduationStarted()).to.equal(true);
    expect(await pair.canGraduate()).to.equal(false);

    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await expect(pair.connect(trader).finalizeGraduation(0, 0, deadline))
      .to.emit(pair, "GraduationFinalized");

    const lpTokenAddress = await pair.hyperswapPair();
    const lpToken = await ethers.getContractAt("MockERC20", lpTokenAddress);

    expect(await pair.graduated()).to.equal(true);
    await expect(pair.setTradingEnabled(true)).to.be.revertedWithCustomError(pair, "AlreadyGraduated");
    expect(await token.totalSupply()).to.equal(ethers.parseEther("937500000"));
    expect(await pair.leverageTokenReserve()).to.equal(0);
    expect(await router.factory()).to.not.equal(ethers.ZeroAddress);
    expect(await leverageToken.balanceOf(lpTokenAddress)).to.equal(ethers.parseEther("9000"));
    expect(await token.balanceOf(lpTokenAddress)).to.equal(ethers.parseEther("187500000"));

    const lock = await lpLock.getLock(await token.getAddress());
    expect(lock.lpPair).to.equal(lpTokenAddress);
    expect(lock.amount).to.be.gt(0);
    expect(await lpToken.balanceOf(await lpLock.getAddress())).to.equal(lock.amount);
    expect(await lpToken.balanceOf(await pair.getAddress())).to.equal(0);
  });

  it("defends graduation against a hostile pre-seeded HyperSwap pair", async function () {
    const { trader, leverageToken, lpLock, pair, token, pricing, hyperswapFactory, router } = await deployFixture();

    const maxBuy = await pricing.maxBuyLeverageTokenIn(await pair.getAddress());
    await pair.connect(trader).buy(maxBuy / 10n ** 12n, 0, 0);
    expect(await pair.graduationStarted()).to.equal(true);

    const tokenAddress = await token.getAddress();
    const leverageTokenAddress = await leverageToken.getAddress();
    const hostilePairAddress = await hyperswapFactory.createPair.staticCall(tokenAddress, leverageTokenAddress);
    await hyperswapFactory.createPair(tokenAddress, leverageTokenAddress);

    await token.connect(trader).transfer(hostilePairAddress, ethers.parseEther("1000"));
    await leverageToken.mint(trader.address, ethers.parseEther("1"));
    await leverageToken.connect(trader).transfer(hostilePairAddress, ethers.parseEther("1"));

    const hostilePair = await ethers.getContractAt("MockHyperSwapV2Pair", hostilePairAddress);
    await hostilePair.connect(trader).mint(trader.address);
    const attackerLp = await hostilePair.balanceOf(trader.address);

    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await pair.connect(trader).finalizeGraduation(0, 0, deadline);

    const lock = await lpLock.getLock(tokenAddress);
    expect(lock.lpPair).to.equal(hostilePairAddress);
    expect(lock.amount).to.be.gt(attackerLp);
    expect(await hostilePair.balanceOf(await lpLock.getAddress())).to.equal(lock.amount);
    expect(await token.allowance(await pair.getAddress(), await router.getAddress())).to.equal(0);
    expect(await leverageToken.allowance(await pair.getAddress(), await router.getAddress())).to.equal(0);
    expect(await router.lastAmountAMin()).to.equal(1);
    expect(await router.lastAmountBMin()).to.equal(1);
    expect(await pair.graduated()).to.equal(true);
  });

});

const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("Rekt core", function () {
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

  async function deployBase() {
    const [owner, creator, trader, keeper] = await ethers.getSigners();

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

    const Zap = await ethers.getContractFactory("RektZap");
    const zapImplementation = await Zap.deploy();
    const Proxy = await ethers.getContractFactory("RektERC1967Proxy");
    const zapProxy = await Proxy.deploy(
      await zapImplementation.getAddress(),
      Zap.interface.encodeFunctionData("initialize", [
        await factory.getAddress(),
        await usdc.getAddress(),
        owner.address
      ])
    );
    const zap = await ethers.getContractAt("RektZap", await zapProxy.getAddress());

    await lpLock.setRegistrar(await factory.getAddress());
    await feeVault.setRegistrar(await factory.getAddress());
    await pricing.setConfigurator(await factory.getAddress(), true);
    await factory.setGraduationRouter(await router.getAddress());
    await factory.setCreatorRouterAllowed(await zap.getAddress(), true);
    await feeVault.registerDepositor(await zap.getAddress());
    await factory.setLeverageTokenAllowed(await leverageToken.getAddress(), true);

    await usdc.mint(creator.address, ethers.parseUnits("20000", 6));
    await usdc.mint(trader.address, ethers.parseUnits("20000", 6));
    await usdc.connect(creator).approve(await zap.getAddress(), ethers.MaxUint256);
    await usdc.connect(trader).approve(await zap.getAddress(), ethers.MaxUint256);

    return {
      owner,
      creator,
      trader,
      keeper,
      usdc,
      leverageToken,
      adapter,
      pricing,
      feeVault,
      lpLock,
      pairImplementation,
      hyperswapFactory,
      factory,
      router,
      zap
    };
  }

  async function createMarket(ctx, { mineDelay = true } = {}) {
    const seedAmount = ethers.parseUnits("20", 6);
    const tx = await ctx.zap.connect(ctx.creator).createToken(
      {
        name: "Rekt HYPE",
        symbol: "rHYPE",
        metadataURI: "ipfs://metadata",
        leverageToken: await ctx.leverageToken.getAddress()
      },
      seedAmount
    );
    const receipt = await tx.wait();
    const event = receipt.logs
      .map((log) => {
        try {
          return ctx.zap.interface.parseLog(log);
        } catch {
          return null;
        }
      })
      .find((log) => log && log.name === "TokenCreated");

    const pair = await ethers.getContractAt("RektPair", event.args.pair);
    const token = await ethers.getContractAt("RektToken", event.args.token);
    if (mineDelay) {
      await ethers.provider.send("hardhat_mine", ["0x4"]);
    }
    return { ...ctx, pair, token, seedAmount };
  }

  async function grossUsdcForMaxBuy(ctx) {
    const maxBuyLt = await ctx.pricing.maxBuyLeverageTokenIn(await ctx.pair.getAddress());
    const baseToConvert = await ctx.leverageToken.ltToBaseAmount(maxBuyLt);
    const totalFeeBps =
      BigInt(await ctx.pair.protocolFeeBps()) +
      BigInt(await ctx.pair.creatorFeeBps()) +
      BigInt(await ctx.pair.keeperFeeBps());
    return (baseToConvert * 10000n + (10000n - totalFeeBps) - 1n) / (10000n - totalFeeBps);
  }

  async function deployFixture(options) {
    return createMarket(await deployBase(), options);
  }

  it("creates a market through our Zap and accrues seed fees", async function () {
    const { creator, leverageToken, pair, token, factory, feeVault } = await deployFixture();

    expect(await token.name()).to.equal("Rekt HYPE");
    expect(await token.symbol()).to.equal("rHYPE");
    expect(await token.pair()).to.equal(await pair.getAddress());
    expect(await token.owner()).to.equal(await factory.getAddress());
    expect(await pair.creator()).to.equal(creator.address);
    expect(await pair.leverageToken()).to.equal(await leverageToken.getAddress());
    expect(await factory.pairCount()).to.equal(1);
    expect(await feeVault.creatorBalance(creator.address)).to.equal(ethers.parseUnits("0.05", 6));
    expect(await feeVault.protocolBalance()).to.equal(ethers.parseUnits("0.1", 6));
    expect(await feeVault.keeperReserveBalance()).to.equal(ethers.parseUnits("0.002", 6));
  });

  it("blocks direct factory creation and routes creation through Zap", async function () {
    const { creator, factory, leverageToken } = await deployBase();

    await expect(
      factory.connect(creator).createMarket("Direct", "DIR", "ipfs://direct", await leverageToken.getAddress())
    ).to.be.revertedWithCustomError(factory, "NotCreatorRouter");
  });

  it("uses Alt-style two-step ownership for the factory", async function () {
    const { owner, trader, factory } = await deployBase();

    await expect(factory.connect(owner).transferOwnership(trader.address))
      .to.emit(factory, "OwnershipTransferStarted")
      .withArgs(owner.address, trader.address);

    expect(await factory.owner()).to.equal(owner.address);
    expect(await factory.pendingOwner()).to.equal(trader.address);

    await factory.connect(trader).acceptOwnership();
    expect(await factory.owner()).to.equal(trader.address);
    expect(await factory.pendingOwner()).to.equal(ethers.ZeroAddress);
  });

  it("only lets Zap rotate to a factory that already allowlists it", async function () {
    const ctx = await deployBase();
    const Factory = await ethers.getContractFactory("RektFactory");
    const nextFactory = await Factory.deploy(
      await ctx.usdc.getAddress(),
      await ctx.adapter.getAddress(),
      await ctx.pricing.getAddress(),
      await ctx.feeVault.getAddress(),
      await ctx.lpLock.getAddress(),
      await ctx.pairImplementation.getAddress(),
      ctx.owner.address,
      ethers.ZeroAddress
    );

    await expect(ctx.zap.connect(ctx.owner).setFactory(await nextFactory.getAddress()))
      .to.be.revertedWithCustomError(ctx.zap, "FactoryNotConfigured");

    await nextFactory.setCreatorRouterAllowed(await ctx.zap.getAddress(), true);
    await expect(ctx.zap.connect(ctx.owner).setFactory(await nextFactory.getAddress()))
      .to.emit(ctx.zap, "FactoryUpdated")
      .withArgs(await ctx.factory.getAddress(), await nextFactory.getAddress());
  });

  it("accepts Bounce factory LTs through GlobalStorage without a manual factory allowlist", async function () {
    const ctx = await deployBase();
    const MockBounceFactory = await ethers.getContractFactory("MockBounceFactory");
    const bounceFactory = await MockBounceFactory.deploy();
    await bounceFactory.setLtExists(await ctx.leverageToken.getAddress(), true);
    const MockBounceGlobalStorage = await ethers.getContractFactory("MockBounceGlobalStorage");
    const bounceGlobalStorage = await MockBounceGlobalStorage.deploy(await bounceFactory.getAddress());

    await ctx.factory.setLeverageTokenAllowed(await ctx.leverageToken.getAddress(), false);
    await ctx.factory.setBounceGlobalStorage(await bounceGlobalStorage.getAddress());

    expect(await ctx.factory.allowedLeverageToken(await ctx.leverageToken.getAddress())).to.equal(true);
    await createMarket(ctx);
  });

  it("allows Chinese token metadata but rejects oversized launch strings", async function () {
    const { creator, leverageToken, zap } = await deployBase();

    await expect(zap.connect(creator).createToken(
      {
        name: "泡沫测试",
        symbol: "泡沫",
        metadataURI: "data:application/json,%7B%22description%22%3A%22zh%22%7D",
        leverageToken: await leverageToken.getAddress()
      },
      ethers.parseUnits("20", 6)
    )).to.emit(zap, "TokenCreated");

    await expect(zap.connect(creator).createToken(
      {
        name: "a".repeat(97),
        symbol: "LONG",
        metadataURI: "ipfs://metadata",
        leverageToken: await leverageToken.getAddress()
      },
      ethers.parseUnits("20", 6)
    )).to.be.revertedWithCustomError(zap, "InvalidInput");
  });

  it("caps total trading fees at the Alt-style 2% ceiling", async function () {
    const { factory } = await deployBase();

    await expect(factory.setFeeConfig(170, 30, 1)).to.be.revertedWithCustomError(factory, "FeeTooHigh");
    await expect(factory.setFeeConfig(169, 30, 1)).to.not.be.reverted;
  });

  it("freezes core pair parameters after the creator seed buy", async function () {
    const { pair, feeVault } = await deployFixture();

    await expect(pair.setFeeConfig(await feeVault.getAddress(), 0, 0, 0)).to.be.revertedWithCustomError(
      pair,
      "MarketAlreadyActive"
    );
  });

  it("only lets pair implementation change before the first market, matching Alt's frozen live-curve surface", async function () {
    const ctx = await deployBase();
    const Pair = await ethers.getContractFactory("MockRektPairV2");
    const nextImplementation = await Pair.deploy();

    await expect(ctx.factory.connect(ctx.trader).setPairImplementation(await nextImplementation.getAddress()))
      .to.be.reverted;

    await expect(ctx.factory.connect(ctx.owner).setPairImplementation(await nextImplementation.getAddress()))
      .to.emit(ctx.factory, "PairImplementationUpdated");

    expect(await ctx.factory.pairImplementation()).to.equal(await nextImplementation.getAddress());

    const nextMarket = await createMarket(ctx);
    const upgradedNewPair = await ethers.getContractAt("MockRektPairV2", await nextMarket.pair.getAddress());
    expect(await upgradedNewPair.version()).to.equal(2);

    const laterImplementation = await Pair.deploy();
    await expect(ctx.factory.connect(ctx.owner).setPairImplementation(await laterImplementation.getAddress()))
      .to.be.revertedWithCustomError(ctx.factory, "PairImplementationFrozen");
  });

  it("buys and sells through Zap, pair, adapter, and fee vault", async function () {
    const { trader, usdc, zap, pair, token, feeVault, creator, leverageToken, adapter } = await deployFixture();

    const feeVaultBefore = await usdc.balanceOf(await feeVault.getAddress());
    const creatorFeesBefore = await feeVault.creatorBalance(creator.address);
    const protocolFeesBefore = await feeVault.protocolBalance();
    const keeperReserveBefore = await feeVault.keeperReserveBalance();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);

    const traderTokenBalance = await token.balanceOf(trader.address);
    expect(traderTokenBalance).to.be.gt(0);
    expect(await usdc.balanceOf(await feeVault.getAddress())).to.equal(feeVaultBefore + ethers.parseUnits("0.76", 6));
    expect(await feeVault.creatorBalance(creator.address)).to.equal(creatorFeesBefore + ethers.parseUnits("0.25", 6));
    expect(await feeVault.protocolBalance()).to.equal(protocolFeesBefore + ethers.parseUnits("0.5", 6));
    expect(await feeVault.keeperReserveBalance()).to.equal(keeperReserveBefore + ethers.parseUnits("0.01", 6));

    await token.connect(trader).approve(await zap.getAddress(), ethers.MaxUint256);
    const sellAmount = traderTokenBalance / 2n;
    await zap.connect(trader).sell(await pair.getAddress(), await token.getAddress(), sellAmount, 0);

    expect(await token.balanceOf(trader.address)).to.equal(traderTokenBalance - sellAmount);
    expect(await leverageToken.allowance(await pair.getAddress(), await adapter.getAddress())).to.equal(0);
    expect(await usdc.balanceOf(await feeVault.getAddress())).to.be.gt(feeVaultBefore + ethers.parseUnits("0.76", 6));
  });

  it("rejects direct Pair trades so users enter through the Alt-style Zap route", async function () {
    const { trader, usdc, zap, pair, token } = await deployFixture();

    await usdc.connect(trader).approve(await pair.getAddress(), ethers.MaxUint256);
    await expect(pair.connect(trader).buy(ethers.parseUnits("20", 6), 0, 0))
      .to.be.revertedWithCustomError(pair, "Unauthorized");

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);
    const traderTokenBalance = await token.balanceOf(trader.address);
    await token.connect(trader).approve(await pair.getAddress(), ethers.MaxUint256);
    await expect(pair.connect(trader).sell(traderTokenBalance / 2n, 0))
      .to.be.revertedWithCustomError(pair, "Unauthorized");
  });

  it("supports EIP-2612 permit for first-sell approval like Alt", async function () {
    const { trader, zap, pair, token } = await deployFixture();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);
    const sellAmount = (await token.balanceOf(trader.address)) / 2n;
    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    const chainId = (await ethers.provider.getNetwork()).chainId;
    const signature = await trader.signTypedData(
      {
        name: await token.name(),
        version: "1",
        chainId,
        verifyingContract: await token.getAddress()
      },
      {
        Permit: [
          { name: "owner", type: "address" },
          { name: "spender", type: "address" },
          { name: "value", type: "uint256" },
          { name: "nonce", type: "uint256" },
          { name: "deadline", type: "uint256" }
        ]
      },
      {
        owner: trader.address,
        spender: await zap.getAddress(),
        value: sellAmount,
        nonce: await token.nonces(trader.address),
        deadline
      }
    );
    const { v, r, s } = ethers.Signature.from(signature);

    await zap.connect(trader).sellWithPermit(await pair.getAddress(), await token.getAddress(), sellAmount, 0, {
      value: sellAmount,
      deadline,
      v,
      r,
      s
    });

    expect(await token.allowance(trader.address, await zap.getAddress())).to.equal(0);
  });

  it("rejects buys whose post-fee Bounce mint amount is below the LT floor", async function () {
    const { trader, zap, pair } = await deployFixture();

    await expect(
      zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("10", 6), 0, 0)
    ).to.be.revertedWithCustomError(pair, "AmountTooSmall");

    await expect(
      zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("10.13", 6), 0, 0)
    ).to.not.be.reverted;
  });

  it("caps an oversize closing buy and refunds unused USDC", async function () {
    const ctx = await deployBase();
    await ctx.factory.setFeeConfig(50, 25, 1);
    const { trader, usdc, zap, pair, token, pricing, feeVault, creator } = await createMarket(ctx);

    const pairAddress = await pair.getAddress();
    const closingGross = await grossUsdcForMaxBuy({ ...ctx, pair });
    expect(closingGross).to.be.gt(ethers.parseUnits("9000", 6));
    expect(closingGross).to.be.lt(ethers.parseUnits("9100", 6));

    const overpay = ethers.parseUnits("100", 6);
    const traderBalanceBefore = await usdc.balanceOf(trader.address);
    const feeVaultBefore = await usdc.balanceOf(await feeVault.getAddress());

    await expect(zap.connect(trader).buy(pairAddress, closingGross + overpay, 0, 0))
      .to.emit(pair, "GraduationStarted");

    expect(await usdc.balanceOf(trader.address)).to.be.closeTo(traderBalanceBefore - closingGross, 2n);
    expect(await usdc.balanceOf(await feeVault.getAddress())).to.be.closeTo(
      feeVaultBefore + (closingGross * 76n) / 10000n,
      1n
    );
    expect(await feeVault.creatorBalance(creator.address)).to.equal(
      ethers.parseUnits("0.05", 6) + (closingGross * 25n) / 10000n
    );
    expect(await token.totalSupply()).to.equal(ethers.parseEther("750000000"));
    expect(await pair.graduated()).to.equal(false);
    expect(await pair.graduationStarted()).to.equal(true);
    expect(await pair.tradingEnabled()).to.equal(false);
    expect(await pair.leverageTokenReserve()).to.equal(ethers.parseEther("9000"));
  });

  it("prorates fees when a closing buy must mint at the LT floor", async function () {
    const ctx = await deployBase();
    await ctx.factory.setCurveConfig(
      ethers.parseUnits("3000", 6),
      ethers.parseEther("1000000000"),
      ethers.parseEther("250000000"),
      ethers.parseUnits("25", 6)
    );
    const { trader, usdc, zap, pair, pricing, feeVault, leverageToken } = await createMarket(ctx);

    const pairAddress = await pair.getAddress();
    const maxBuyLt = await pricing.maxBuyLeverageTokenIn(pairAddress);
    const maxBuyBase = await leverageToken.ltToBaseAmount(maxBuyLt);
    expect(maxBuyBase).to.be.lt(ethers.parseUnits("10", 6));

    const usdcBefore = await usdc.balanceOf(trader.address);
    const ltBefore = await leverageToken.balanceOf(trader.address);
    const feeVaultBefore = await usdc.balanceOf(await feeVault.getAddress());
    const floorGross = (ethers.parseUnits("10", 6) * 10000n + 9924n - 1n) / 9924n;
    const fullFloorFee = (floorGross * 76n) / 10000n;

    await expect(zap.connect(trader).buy(pairAddress, ethers.parseUnits("20", 6), 0, 0))
      .to.emit(pair, "GraduationStarted");

    const usdcSpent = usdcBefore - await usdc.balanceOf(trader.address);
    const feeDelta = (await usdc.balanceOf(await feeVault.getAddress())) - feeVaultBefore;

    expect(await leverageToken.balanceOf(trader.address)).to.be.gt(ltBefore);
    expect(feeDelta).to.be.lt(fullFloorFee);
    expect(usdcSpent).to.be.lt(ethers.parseUnits("10", 6) + fullFloorFee);
    expect(await pair.graduationStarted()).to.equal(true);
  });

  it("keeps the three-block creator seed window Alt uses", async function () {
    const { trader, zap, pair } = await deployFixture({ mineDelay: false });

    await expect(
      zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("20", 6), 0, 0)
    ).to.be.revertedWithCustomError(pair, "TradingNotOpen");

    await ethers.provider.send("hardhat_mine", ["0x4"]);
    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("20", 6), 0, 0);
  });

  it("lets creators claim their accrued USDC fees", async function () {
    const { creator, usdc, feeVault } = await deployFixture();

    const claimable = await feeVault.creatorBalance(creator.address);
    const balanceBefore = await usdc.balanceOf(creator.address);

    await feeVault.connect(creator).claimCreator();

    expect(await feeVault.creatorBalance(creator.address)).to.equal(0);
    expect(await usdc.balanceOf(creator.address)).to.equal(balanceBefore + claimable);
  });

  it("rejects Zap trades against pairs that were not created by our factory", async function () {
    const { trader, usdc, zap } = await deployBase();
    const LegacyPair = await ethers.getContractFactory("MockLegacyRektPair");
    const legacyPair = await LegacyPair.deploy(await usdc.getAddress());

    const amount = ethers.parseUnits("10", 6);
    await expect(zap.connect(trader).buy(await legacyPair.getAddress(), amount, 0, 0))
      .to.be.revertedWithCustomError(zap, "PairNotTrading");

    expect(await usdc.balanceOf(await legacyPair.getAddress())).to.equal(0);
  });

  it("rejects graduated-looking external pairs before moving user funds", async function () {
    const { trader, creator, usdc, leverageToken, adapter, feeVault, hyperswapFactory, zap } = await deployBase();
    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const meme = await MockERC20.deploy("Legacy Meme", "LMEME", 18);
    const LegacyPair = await ethers.getContractFactory("MockLegacyRektPair");
    const legacyPair = await LegacyPair.deploy(await usdc.getAddress());

    const v2PairAddress = await hyperswapFactory.createPair.staticCall(await meme.getAddress(), await leverageToken.getAddress());
    await hyperswapFactory.createPair(await meme.getAddress(), await leverageToken.getAddress());
    await meme.mint(v2PairAddress, ethers.parseEther("100000"));
    await leverageToken.mint(v2PairAddress, ethers.parseEther("1000"));
    const v2Pair = await ethers.getContractAt("MockHyperSwapV2Pair", v2PairAddress);
    await v2Pair.sync();

    await legacyPair.configureGraduated(
      await meme.getAddress(),
      await leverageToken.getAddress(),
      v2PairAddress,
      await adapter.getAddress(),
      await feeVault.getAddress(),
      creator.address
    );

    const traderUsdcBefore = await usdc.balanceOf(trader.address);
    await expect(zap.connect(trader).buy(await legacyPair.getAddress(), ethers.parseUnits("100", 6), 0, 0))
      .to.be.revertedWithCustomError(zap, "PairNotTrading");

    expect(await usdc.balanceOf(trader.address)).to.equal(traderUsdcBefore);
    expect(await meme.balanceOf(trader.address)).to.equal(0);
  });

  it("lets the owner claim keeper reserve without touching creator or protocol balances", async function () {
    const { owner, creator, trader, usdc, zap, pair, feeVault } = await deployFixture();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);

    const creatorClaimable = await feeVault.creatorBalance(creator.address);
    const protocolClaimable = await feeVault.protocolBalance();
    const keeperClaimable = await feeVault.keeperReserveBalance();
    const ownerBalanceBefore = await usdc.balanceOf(owner.address);

    expect(keeperClaimable).to.equal(ethers.parseUnits("0.012", 6));
    await expect(feeVault.connect(trader).claimKeeperReserve()).to.be.reverted;
    await feeVault.connect(owner).claimKeeperReserve();

    expect(await feeVault.keeperReserveBalance()).to.equal(0);
    expect(await feeVault.creatorBalance(creator.address)).to.equal(creatorClaimable);
    expect(await feeVault.protocolBalance()).to.equal(protocolClaimable);
    expect(await usdc.balanceOf(owner.address)).to.equal(ownerBalanceBefore + keeperClaimable);
  });

  it("keeps Zap fees alive after graduation on HyperSwap", async function () {
    const { trader, usdc, zap, pair, token, pricing, feeVault, creator, leverageToken } = await deployFixture();

    const closingGross = await grossUsdcForMaxBuy({
      trader,
      usdc,
      zap,
      pair,
      token,
      pricing,
      feeVault,
      creator,
      leverageToken
    });
    await zap.connect(trader).buy(await pair.getAddress(), closingGross, 0, 0);

    expect(await pair.graduated()).to.equal(false);
    expect(await pair.graduationStarted()).to.equal(true);
    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await expect(pair.finalizeGraduation(0, 0, deadline))
      .to.emit(pair, "GraduationFinalized");
    expect(await pair.graduated()).to.equal(true);
    expect(await pair.hyperswapPair()).to.not.equal(ethers.ZeroAddress);

    const creatorFeesBefore = await feeVault.creatorBalance(creator.address);
    const protocolFeesBefore = await feeVault.protocolBalance();
    const keeperReserveBefore = await feeVault.keeperReserveBalance();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);

    expect(await feeVault.creatorBalance(creator.address)).to.equal(creatorFeesBefore + ethers.parseUnits("0.25", 6));
    expect(await feeVault.protocolBalance()).to.equal(protocolFeesBefore + ethers.parseUnits("0.5", 6));
    expect(await feeVault.keeperReserveBalance()).to.equal(keeperReserveBefore + ethers.parseUnits("0.01", 6));

    const postBuyBalance = await token.balanceOf(trader.address);
    await token.connect(trader).approve(await zap.getAddress(), ethers.MaxUint256);
    const dustSellAmount = postBuyBalance / 1000n;
    const dustSellUsdcBefore = await usdc.balanceOf(trader.address);
    await zap.connect(trader).sell(await pair.getAddress(), await token.getAddress(), dustSellAmount, 0);
    expect(await usdc.balanceOf(trader.address)).to.be.gt(dustSellUsdcBefore);

    await zap.connect(trader).sell(await pair.getAddress(), await token.getAddress(), postBuyBalance / 10n, 0);

    expect(await feeVault.creatorBalance(creator.address)).to.be.gt(creatorFeesBefore + ethers.parseUnits("0.25", 6));
    expect(await usdc.balanceOf(await feeVault.getAddress())).to.be.gt(0);
  });

  it("lets an LT-appreciation buy enter Alt-style phase-one graduation inline", async function () {
    const { trader, adapter, zap, pair } = await deployFixture();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);
    await adapter.setUsdcPerLt(ethers.parseUnits("100", 6));

    expect(await pair.canGraduate()).to.equal(true);
    await expect(zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0))
      .to.emit(pair, "GraduationStarted");

    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await expect(pair.finalizeGraduation(0, 0, deadline))
      .to.emit(pair, "GraduationFinalized");
    expect(await pair.graduated()).to.equal(true);
    expect(await pair.isGraduating()).to.equal(false);
  });

  it("can lower the graduation value for a controlled smoke test", async function () {
    const ctx = await deployBase();
    await ctx.factory.setCurveConfig(
      ethers.parseUnits("3000", 6),
      ethers.parseEther("1000000000"),
      ethers.parseEther("250000000"),
      ethers.parseUnits("1", 6)
    );

    const { pair, token } = await createMarket(ctx);

    expect(await pair.canGraduate()).to.equal(false);
    expect(await pair.graduated()).to.equal(false);
    expect(await pair.graduationStarted()).to.equal(true);
  });

  it("persists Alt-style phase one when Zap cannot finalize phase two", async function () {
    const ctx = await deployBase();
    await ctx.factory.setCurveConfig(
      ethers.parseUnits("3000", 6),
      ethers.parseEther("1000000000"),
      ethers.parseEther("250000000"),
      ethers.parseUnits("1", 6)
    );
    await ctx.factory.setGraduationRouter(ctx.owner.address);

    const { pair, token } = await createMarket(ctx);

    expect(await pair.canGraduate()).to.equal(false);
    expect(await pair.graduated()).to.equal(false);
    expect(await pair.graduationStarted()).to.equal(true);
    expect(await pair.isGraduating()).to.equal(true);
    expect(await pair.tradingEnabled()).to.equal(false);
    expect(await pair.pendingGraduationMemeTokenAmount()).to.be.gt(0);
    expect(await pair.pendingGraduationLeverageTokenAmount()).to.be.gt(0);

    await expect(ctx.zap.connect(ctx.trader).buy(await pair.getAddress(), ethers.parseUnits("10", 6), 0, 0))
      .to.be.revertedWithCustomError(ctx.zap, "TokenIsGraduating");
    await expect(ctx.zap.connect(ctx.trader).sell(await pair.getAddress(), await token.getAddress(), 1, 0))
      .to.be.revertedWithCustomError(ctx.zap, "TokenIsGraduating");
  });

  it("lets a keeper trigger phase one when LT appreciation makes the market graduatable", async function () {
    const { keeper, trader, adapter, zap, pair } = await deployFixture();

    await zap.connect(trader).buy(await pair.getAddress(), ethers.parseUnits("100", 6), 0, 0);
    await adapter.setUsdcPerLt(ethers.parseUnits("100", 6));

    expect(await pair.canGraduate()).to.equal(true);
    expect(await pair.graduationStarted()).to.equal(false);

    await expect(pair.connect(keeper).triggerGraduation())
      .to.emit(pair, "GraduationStarted");

    expect(await pair.isGraduating()).to.equal(true);
    expect(await pair.tradingEnabled()).to.equal(false);
    expect(await pair.pendingGraduationMemeTokenAmount()).to.be.gt(0);
    expect(await pair.pendingGraduationLeverageTokenAmount()).to.be.gt(0);
  });

  it("lets a keeper finish fallback graduation without owner approval even if owner paused the pair", async function () {
    const ctx = await deployFixture();
    const { owner, trader, zap, pair } = ctx;

    const closingGross = await grossUsdcForMaxBuy(ctx);
    await expect(zap.connect(trader).buy(await pair.getAddress(), closingGross, 0, 0))
      .to.emit(pair, "GraduationStarted");

    expect(await pair.graduationStarted()).to.equal(true);
    expect(await pair.tradingEnabled()).to.equal(false);

    await pair.connect(owner).pause();
    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await expect(pair.connect(trader).finalizeGraduation(0, 0, deadline))
      .to.emit(pair, "GraduationFinalized");
    expect(await pair.graduated()).to.equal(true);
  });

  it("lets a different address pay the fallback graduation gas", async function () {
    const ctx = await deployFixture();
    const { trader, keeper, zap, pair } = ctx;

    const closingGross = await grossUsdcForMaxBuy(ctx);
    await expect(zap.connect(trader).buy(await pair.getAddress(), closingGross, 0, 0))
      .to.emit(pair, "GraduationStarted");

    const deadline = BigInt((await ethers.provider.getBlock("latest")).timestamp) + 1800n;
    await expect(pair.connect(keeper).finalizeGraduation(0, 0, deadline))
      .to.emit(pair, "GraduationFinalized");
    expect(await pair.graduated()).to.equal(true);
  });
});

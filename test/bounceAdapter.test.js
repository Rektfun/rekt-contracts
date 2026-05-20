const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("BounceDirectAdapter", function () {
  async function deployFixture() {
    const [owner, pair, trader] = await ethers.getSigners();

    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const usdc = await MockERC20.deploy("USD Coin", "USDC", 6);

    const MockBounce = await ethers.getContractFactory("MockBounceLeveragedToken");
    const leverageToken = await MockBounce.deploy(await usdc.getAddress());

    const Adapter = await ethers.getContractFactory("BounceDirectAdapter");
    const adapter = await Adapter.deploy(await usdc.getAddress(), owner.address, ethers.ZeroAddress);

    await usdc.mint(pair.address, ethers.parseUnits("1000", 6));

    return { owner, pair, trader, usdc, leverageToken, adapter };
  }

  it("requires leverage token allowlist", async function () {
    const { pair, usdc, leverageToken, adapter } = await deployFixture();

    await usdc.connect(pair).approve(await adapter.getAddress(), ethers.MaxUint256);
    await expect(
      adapter.connect(pair).mint(await leverageToken.getAddress(), ethers.parseUnits("10", 6), 0, pair.address)
    ).to.be.revertedWithCustomError(adapter, "LeverageTokenNotAllowed");
  });

  it("mints and redeems through Bounce-style interface", async function () {
    const { owner, pair, usdc, leverageToken, adapter } = await deployFixture();

    await adapter.connect(owner).setLeverageTokenAllowed(await leverageToken.getAddress(), true);
    await usdc.connect(pair).approve(await adapter.getAddress(), ethers.MaxUint256);

    const usdcIn = ethers.parseUnits("100", 6);
    await adapter.connect(pair).mint(await leverageToken.getAddress(), usdcIn, 0, pair.address);
    const ltBalance = await leverageToken.balanceOf(pair.address);
    expect(ltBalance).to.equal(ethers.parseEther("100"));
    expect(await usdc.allowance(await adapter.getAddress(), await leverageToken.getAddress())).to.equal(0);

    await leverageToken.connect(pair).approve(await adapter.getAddress(), ethers.MaxUint256);
    await adapter.connect(pair).redeem(await leverageToken.getAddress(), ltBalance / 2n, 0, pair.address);

    expect(await leverageToken.balanceOf(pair.address)).to.equal(ethers.parseEther("50"));
    expect(await usdc.balanceOf(pair.address)).to.equal(ethers.parseUnits("950", 6));
  });

  it("can allow a verified token with an unavailable baseAsset read through the explicit unchecked path", async function () {
    const { owner, leverageToken, adapter } = await deployFixture();

    await expect(adapter.connect(owner).setLeverageTokenAllowedUnchecked(await leverageToken.getAddress(), true))
      .to.emit(adapter, "LeverageTokenAllowedUnchecked")
      .withArgs(await leverageToken.getAddress(), true);

    expect(await adapter.allowedLeverageToken(await leverageToken.getAddress())).to.equal(true);
  });

  it("accepts Bounce factory LTs through GlobalStorage without a manual allowlist", async function () {
    const { owner, pair, usdc, leverageToken, adapter } = await deployFixture();

    const MockBounceFactory = await ethers.getContractFactory("MockBounceFactory");
    const bounceFactory = await MockBounceFactory.deploy();
    await bounceFactory.setLtExists(await leverageToken.getAddress(), true);
    const MockBounceGlobalStorage = await ethers.getContractFactory("MockBounceGlobalStorage");
    const bounceGlobalStorage = await MockBounceGlobalStorage.deploy(await bounceFactory.getAddress());
    await adapter.connect(owner).setBounceGlobalStorage(await bounceGlobalStorage.getAddress());

    expect(await adapter.allowedLeverageToken(await leverageToken.getAddress())).to.equal(true);

    await usdc.connect(pair).approve(await adapter.getAddress(), ethers.MaxUint256);
    await adapter.connect(pair).mint(await leverageToken.getAddress(), ethers.parseUnits("25", 6), 0, pair.address);

    expect(await leverageToken.balanceOf(pair.address)).to.equal(ethers.parseEther("25"));
  });
});

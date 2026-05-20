const { expect } = require("chai");
const { artifacts } = require("hardhat");
const fs = require("fs");
const path = require("path");

describe("RektLPLock safety invariant", function () {
  it("keeps the Alt-style locker ABI free of LP withdrawal or rescue methods", async function () {
    const artifact = await artifacts.readArtifact("RektLPLock");
    const forbidden = new Set([
      "emergencyWithdraw",
      "recoverToken",
      "release",
      "removeLiquidity",
      "rescueERC20",
      "rescueToken",
      "transferLp",
      "unlock",
      "withdraw"
    ]);

    const exposedForbiddenMethods = artifact.abi
      .filter((entry) => entry.type === "function" && forbidden.has(entry.name))
      .map((entry) => entry.name);

    expect(exposedForbiddenMethods).to.deep.equal([]);
  });

  it("does not ship two-step LP recovery scripts", function () {
    const scriptsDir = path.join(__dirname, "..", "scripts");
    const scriptFiles = fs
      .readdirSync(scriptsDir)
      .filter((file) => file.endsWith(".js"))
      .map((file) => path.join(scriptsDir, file));

    const unsafeScripts = scriptFiles.filter((file) => {
      const content = fs.readFileSync(file, "utf8");
      const hasLpRecoveryIntent = /\brecoverLp\b|\brecoverERC20\b|recover.*lp/i.test(content);
      const hasSeparateLpPairStep = /sendLpToPair|burnLp|\.burn\s*\(/i.test(content);
      return hasLpRecoveryIntent && hasSeparateLpPairStep;
    });

    expect(unsafeScripts.map((file) => path.basename(file))).to.deep.equal([]);
  });
});

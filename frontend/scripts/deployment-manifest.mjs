/** Read-only Base Sepolia release inspection. Usage:
 * PSP_RPC_URL=... PSP_ZAPIN=... PSP_ZAPOUT=... PSP_FAUCET=... PSP_REINVESTOR=...
 * PSP_FACTORY_CREATION_TX=... node --experimental-strip-types frontend/scripts/deployment-manifest.mjs FACTORY OUTPUT.json [FRONTEND.env]
 * Never pass private keys. Rehearsals require PSP_MANIFEST_REHEARSAL=1 and a loopback Anvil RPC.
 */
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { execFileSync } from 'node:child_process'
import { createPublicClient, http, isAddress, keccak256, parseAbi } from 'viem'
import { factoryAbi, controllerAbi, hookAbi, stakerAbi } from '../src/lib/abi.ts'
import { BASE_SEPOLIA_POOL_MANAGER, releaseContext, assertRuntimeMatches, verifyFactoryCreation, assertTimingProfile, renderFrontendEnv, discoverRegistryInitCode, discoverInitCodeOracle, readSineDeploymentState, assertSineDataMatches } from './deployment-manifest-lib.mjs'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const addressGetter = name => parseAbi([`function ${name}() view returns(address)`])
const uintGetter = name => parseAbi([`function ${name}() view returns(uint256)`])
const boolGetter = name => parseAbi([`function ${name}() view returns(bool)`])
const loadArtifact = (name, file = name) => JSON.parse(fs.readFileSync(path.join(root, 'out', `${file}.sol`, `${name}.json`)))
const equalAddress = (a, b) => typeof a === 'string' && typeof b === 'string' && a.toLowerCase() === b.toLowerCase()
// RPC errors can contain provider credentials. Give context without printing the transport's error/cause.
async function checked(context, operation) {
  try { return await operation() } catch { throw Error(`Chain inspection failed: ${context}`) }
}

async function main() {
  const [factory, output, frontendOutput, ...extra] = process.argv.slice(2)
  if (!isAddress(factory || '') || !output || extra.length || !process.env.PSP_RPC_URL) {
    throw Error('Provide FACTORY OUTPUT.json [FRONTEND.env] and PSP_RPC_URL')
  }
  if (frontendOutput) {
    const target = path.resolve(frontendOutput)
    const frontendRoot = path.join(root, 'frontend')
    if (path.dirname(target) === frontendRoot && /^\.env(?:\.|$)/.test(path.basename(target))) {
      throw Error('Export to a review artifact outside active frontend .env files')
    }
    if (target === path.resolve(output)) throw Error('Manifest and frontend env need separate output paths')
  }
  for (const target of [output, frontendOutput].filter(Boolean)) {
    if (fs.existsSync(target)) throw Error(`Output already exists: ${target}`)
  }
  const client = createPublicClient({ transport: http(process.env.PSP_RPC_URL) })
  const chainId = await checked('chain ID', () => client.getChainId())
  const rehearsalRequested = process.env.PSP_MANIFEST_REHEARSAL === '1'
  const clientVersion = rehearsalRequested ? await checked('client version', () => client.request({ method: 'web3_clientVersion' })) : ''
  const revision = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim()
  const sourceDirty = execFileSync('git', ['status', '--porcelain', '--untracked-files=all', '--', '.', ':(exclude)broadcast/**'], { cwd: root, encoding: 'utf8' }).trim().length > 0
  const { rehearsal, rehearsalRpc } = releaseContext({ rpcUrl: process.env.PSP_RPC_URL, chainId, clientVersion, rehearsalRequested, sourceDirty })
  const block = await checked('snapshot block', () => client.getBlock())
  const read = (address, abi, functionName, args = []) => checked(`${functionName} at ${address}`, () => client.readContract({ address, abi, functionName, args, blockNumber: block.number }))
  const roundId = await read(factory, factoryAbi, 'currentRoundId')
  if (roundId === 0n) throw Error('Factory genesis birth has not completed')
  const [token, controller, hook, destroyed, name, symbol] = await read(factory, factoryAbi, 'rounds', [roundId])
  const staker = await read(controller, controllerAbi, 'staker')
  const mix = await read(factory, factoryAbi, 'mixETH')
  const registry = await read(factory, factoryAbi, 'referralRegistryOf', [roundId])
  const sine = await readSineDeploymentState(read, factory, hook)
  const addresses = { factory, token, controller, hook, staker, mix, registry }
  if (sine.curve) {
    addresses.sineV3Math = sine.curve.helper
    sine.curve.dataShards.forEach((address, index) => { addresses[`sineV3Data${index}`] = address })
  }
  for (const [name, variable] of Object.entries({ zapIn: 'PSP_ZAPIN', zapOut: 'PSP_ZAPOUT', faucet: 'PSP_FAUCET', reinvestor: 'PSP_REINVESTOR' })) {
    const value = process.env[variable]
    if (value) {
      if (!isAddress(value)) throw Error(`Invalid ${variable}`)
      addresses[name] = value
    } else if (frontendOutput) throw Error(`Frontend export requires ${variable}`)
  }
  for (const name of ['descriptor', 'poolManager', 'hookDeployer', 'controllerDeployer', 'stakerDeployer', 'tokenDeployer']) {
    addresses[name] = await read(factory, addressGetter(name), name)
  }
  if (!equalAddress(addresses.poolManager, BASE_SEPOLIA_POOL_MANAGER)) throw Error('Factory uses a different Base Sepolia PoolManager')
  const owner = await read(factory, addressGetter('owner'), 'owner')
  addresses.hookInitCode = await read(addresses.hookDeployer, addressGetter('initOracle'), 'initOracle')
  addresses.hookCodeFirst = await read(addresses.hookInitCode, addressGetter('first'), 'first')
  addresses.hookCodeSecond = await read(addresses.hookInitCode, addressGetter('second'), 'second')
  const registryInitCode = await discoverRegistryInitCode({
    artifact: loadArtifact('ControllerDeployer'),
    readOracle: () => read(addresses.controllerDeployer, addressGetter('registryInitOracle'), 'registryInitOracle'),
  })
  if (registryInitCode) addresses.registryInitCode = registryInitCode
  const controllerInitCode = await discoverInitCodeOracle({
    artifact: loadArtifact('ControllerDeployer'), getter: 'controllerInitOracle', label: 'controller',
    readOracle: () => read(addresses.controllerDeployer, addressGetter('controllerInitOracle'), 'controllerInitOracle'),
  })
  if (controllerInitCode) {
    addresses.controllerInitCode = controllerInitCode
    addresses.controllerCodeFirst = await read(controllerInitCode, addressGetter('first'), 'first')
    addresses.controllerCodeSecond = await read(controllerInitCode, addressGetter('second'), 'second')
  }
  addresses.artData = await read(addresses.descriptor, addressGetter('artData'), 'artData')
  const artVersion = await read(addresses.descriptor, uintGetter('ART_VERSION'), 'ART_VERSION')
  // Each on-chain art release pairs its descriptor contract with its source
  // store; the staker must freeze exactly the descriptor's version.
  const artReleases = {
    2n: { contract: 'PepeExpandedDescriptor', source: 'src/art/ExpandedPepeArt.sol' },
    3n: { contract: 'PepeDescriptor420', source: 'src/art/PepeArt420.sol' },
  }
  const artRelease = artReleases[artVersion]
  if (!artRelease) throw Error(`Unsupported descriptor art version ${artVersion}`)
  const codeHashes = {}, codes = {}
  for (const [key, address] of Object.entries(addresses)) {
    const code = await checked(`deployed code for ${key}`, () => client.getCode({ address, blockNumber: block.number }))
    if (!code || code === '0x') throw Error(`Missing deployed code: ${key}`)
    codes[key] = code
    codeHashes[key] = keccak256(code)
  }
  // Counterparty/timing immutables are checked via the getters below. Exact
  // executable bytes and metadata distinguish fresh source from legacy APIs
  // with unchanged version numbers (including block-hash genesis art).
  const artifacts = {}
  const runtimeContracts = { sineV3Math: 'SineV3Math', factory: 'PSPFactory', token: 'PSPToken', controller: 'RoundController', hook: 'CurveHook', staker: 'PSPStaker', registry: 'PSPReferralRegistry', mix: 'SepoliaMixETH', descriptor: artRelease.contract, hookDeployer: 'HookDeployer', controllerDeployer: 'ControllerDeployer', stakerDeployer: 'StakerDeployer', tokenDeployer: 'TokenDeployer', hookInitCode: 'HookInitCode', registryInitCode: 'ReferralRegistryInitCode', controllerInitCode: 'ControllerInitCode', zapIn: 'PSPZapIn', zapOut: 'PSPZapOut', faucet: 'MixETHFaucet', reinvestor: 'PSPReinvestor' }
  for (const [key, contract] of Object.entries(runtimeContracts)) {
    if (!addresses[key]) continue
    const artifact = loadArtifact(contract, contract === 'TokenDeployer' ? 'ControllerDeployer' : contract)
    assertRuntimeMatches(codes[key], artifact, key)
    artifacts[key] = { contract, runtimeMatchesIgnoringImmutables: true, artifactRuntimeHash: keccak256(artifact.deployedBytecode.object) }
  }
  if (sine.curve) {
    const generated = JSON.parse(fs.readFileSync(path.join(root, 'scripts/sine_v3_data.json')))
    if (generated.shards.length !== 4) throw Error('Generated sine data count mismatch')
    for (let i = 0; i < 4; i++) {
      const key = `sineV3Data${i}`, expected = generated.shards[i]
      assertSineDataMatches(codes[key], expected, key)
      artifacts[key] = { contract: expected.contract, generatedDataMatches: true, runtimeHash: expected.hash }
    }
  }
  const artHex = fs.readFileSync(path.join(root, artRelease.source), 'utf8').match(/DATA = hex"([0-9a-fA-F]+)"/)[1]
  if (codes.artData.toLowerCase() !== ('0x00' + artHex).toLowerCase()) throw Error('Art storage differs from release source')
  const shards = [codes.hookCodeFirst, codes.hookCodeSecond]
  if (shards.some(code => !code.startsWith('0x00'))) throw Error('Hook code shard is not STOP-prefixed')
  const storedCreationCode = '0x' + shards.map(code => code.slice(4)).join('')
  if (storedCreationCode.toLowerCase() !== loadArtifact('CurveHook').bytecode.object.toLowerCase()) throw Error('On-chain hook creation code differs from the release artifact')
  let controllerCreationCodeMatchesArtifact = false
  if (addresses.controllerInitCode) {
    const controllerShards = [codes.controllerCodeFirst, codes.controllerCodeSecond]
    if (controllerShards.some(code => !code.startsWith('0x00'))) throw Error('Controller code shard is not STOP-prefixed')
    const storedControllerCode = '0x' + controllerShards.map(code => code.slice(4)).join('')
    if (storedControllerCode.toLowerCase() !== loadArtifact('RoundController').bytecode.object.toLowerCase()) throw Error('On-chain controller creation code differs from the release artifact')
    controllerCreationCodeMatchesArtifact = true
  }

  const wiring = {}
  async function wire(role, getter, expected) {
    if (!expected || !equalAddress(await read(addresses[role], addressGetter(getter), getter), expected)) throw Error(`${role}.${getter} wiring mismatch`)
    wiring[`${role}.${getter}`] = expected
  }
  for (const [role, getter, expected] of [
    ['controller', 'factory', factory], ['controller', 'owner', factory], ['controller', 'pspToken', token], ['controller', 'mixETH', mix], ['controller', 'hook', hook],
    ['token', 'factory', factory], ['token', 'controller', controller],
    ['staker', 'controller', controller], ['staker', 'psp', token], ['staker', 'descriptor', addresses.descriptor],
    ['hook', 'controller', controller], ['hook', 'referralRegistry', registry], ['hook', 'poolManager', addresses.poolManager],
    ['registry', 'staker', staker],
  ]) await wire(role, getter, expected)
  if (addresses.registryInitCode) await wire('controllerDeployer', 'registryInitOracle', addresses.registryInitCode)
  if (addresses.controllerInitCode) await wire('controllerDeployer', 'controllerInitOracle', addresses.controllerInitCode)
  if (addresses.sineV3Math) await wire('hook', 'sineV3Table', addresses.sineV3Math)
  const deployerCutTo = await read(factory, addressGetter('deployerCutTo'), 'deployerCutTo')
  await wire('hook', 'deployerCutTo', deployerCutTo)
  if (await read(controller, uintGetter('factoryRoundId'), 'factoryRoundId') !== roundId) throw Error('Controller round ID wiring mismatch')
  if (await read(factory, boolGetter('reservationActive'), 'reservationActive')) throw Error('Factory has an unfinished birth reservation')
  if (!await read(factory, boolGetter('useSine'), 'useSine')) throw Error('Factory is not configured for sine rounds')
  for (const role of ['zapIn', 'zapOut']) if (addresses[role]) {
    await wire(role, 'mixETH', mix)
    await wire(role, 'poolManager', addresses.poolManager)
  }
  if (addresses.faucet) await wire('faucet', 'mixETH', mix)
  if (addresses.reinvestor) for (const [getter, target] of [['staker', staker], ['psp', token], ['mix', mix], ['zapIn', addresses.zapIn]]) await wire('reinvestor', getter, target)

  const { params, curve, minimumBuy, timePerUnit, ticketPrice, potBalance } = sine
  const features = { SINE_RULES_VERSION: sine.sineVersion, TICKET_RULES_VERSION: sine.ticketVersion }
  for (const [role, getter] of [['controller', 'PREDEPOSIT_RULES_VERSION'], ['controller', 'PREDEPOSIT_ART_VERSION'], ['registry', 'PURCHASE_REFERRAL_VERSION'], ['registry', 'REFERRAL_REWARDS_VERSION'], ['staker', 'NFT_INTERFACE_VERSION'], ['staker', 'PEPE_DNA_VERSION'], ...(addresses.reinvestor ? [['reinvestor', 'ATTRIBUTION_VERSION']] : [])]) {
    const version = await read(addresses[role], uintGetter(getter), getter)
    // Rules v4 (survivor greenlist + opt-out auto-roll) is the release profile;
    // everything else keeps its version since the last verified deployment.
    const expected = { PEPE_DNA_VERSION: artVersion, PREDEPOSIT_RULES_VERSION: 4n, PREDEPOSIT_ART_VERSION: 2n }[getter] ?? 1n
    if (version !== expected) throw Error(`Unsupported ${getter}`)
    features[getter] = version
  }
  const supportsAbi = parseAbi(['function supportsInterface(bytes4) view returns(bool)'])
  features.nftInterfaces = {}
  for (const [label, id] of Object.entries({ erc165: '0x01ffc9a7', erc721: '0x80ac58cd', metadata: '0x5b5e139f', invalid: '0xffffffff' })) {
    const supported = await read(staker, supportsAbi, 'supportsInterface', [id])
    if (supported !== (label !== 'invalid')) throw Error(`NFT ${label} interface mismatch`)
    features.nftInterfaces[label] = supported
  }
  features.genesisPreview = { wallet: '0x0000000000000000000000000000000000000001', dna: await read(staker, stakerAbi, 'genesisPepeDna', ['0x0000000000000000000000000000000000000001']) }
  features.genesisArt = 'deposit-time-selected-pepe-with-permanent-dna-reservation'
  await read(staker, stakerAbi, 'dnaOf', [0n])
  if (await read(staker, stakerAbi, 'isPepeAvailable', [0n])) throw Error('Zero chosen NFT ID is unexpectedly available')
  const timings = { PREDEPOSIT_RULES_VERSION: features.PREDEPOSIT_RULES_VERSION }
  const v4 = features.PREDEPOSIT_RULES_VERSION === 4n
  for (const name of [v4 ? 'GREEN_DURATION' : 'PREDEPOSIT_DURATION', 'VEST_DURATION', 'PREDEPOSIT_CAP_PER_WALLET', 'PREDEPOSIT_CAP', 'predepositStartTime']) {
    timings[name] = await read(controller, uintGetter(name), name)
  }
  if (v4) {
    for (const name of ['OPEN_DURATION', 'COOLDOWN_DURATION', 'OPEN_PER_WALLET', 'GREEN_PER_WALLET']) timings[name] = await read(controller, uintGetter(name), name)
    timings.factoryGenesisOpenWindowSec = await read(factory, uintGetter('genesisOpenWindowSec'), 'genesisOpenWindowSec')
    timings.factoryOpenWindowSec = await read(factory, uintGetter('openWindowSec'), 'openWindowSec')
    timings.prevStaker = (await read(controller, addressGetter('PREV_STAKER'), 'PREV_STAKER')).toLowerCase()
    timings.factoryCooldownWindowSec = await read(factory, uintGetter('cooldownWindowSec'), 'cooldownWindowSec')
  }
  timings.detWindow = await read(hook, uintGetter('detWindow'), 'detWindow')
  timings.packed = await read(factory, uintGetter('roundTimings'), 'roundTimings')
  timings.epochSize = await read(staker, uintGetter('epochSize'), 'epochSize')
  assertTimingProfile(timings)
  const feeBps = {}
  for (const [name, expected] of Object.entries({ FEE_BPS_PRE_WAVE: 1000n, FEE_BPS_ABOVE_WAVE: 250n, STAKER_BPS: 6000n, POT_BPS: 3500n, REFERRAL_LEG_BPS: 500n, DEPLOYER_BPS: 100n })) {
    feeBps[name] = await read(hook, uintGetter(name), name)
    if (feeBps[name] !== expected) throw Error(`${name} differs from approved fee rules`)
  }
  const mode = await read(hook, hookAbi, 'mode')
  let deployment
  if (process.env.PSP_FACTORY_CREATION_TX) {
    if (!/^0x[0-9a-f]{64}$/i.test(process.env.PSP_FACTORY_CREATION_TX)) throw Error('Invalid PSP_FACTORY_CREATION_TX')
    const receipt = await checked('factory creation receipt', () => client.getTransactionReceipt({ hash: process.env.PSP_FACTORY_CREATION_TX }))
    const creationBlock = await checked('factory creation block', () => client.getBlock({ blockNumber: receipt.blockNumber }))
    deployment = verifyFactoryCreation({ factory, receipt, canonicalBlockHash: creationBlock.hash, snapshotBlock: block.number })
  } else if (frontendOutput) throw Error('Frontend export requires PSP_FACTORY_CREATION_TX from the confirmed deployment')
  // Detect a reorganization while collecting reads at the pinned block.
  const finalBlock = await checked('snapshot recheck', () => client.getBlock({ blockNumber: block.number }))
  if (finalBlock.hash !== block.hash) throw Error('Snapshot block changed during inspection; retry')
  const manifest = { schema: v4 ? 5 : sine.sineVersion === 3n ? 4 : 3, chainId, block: block.number, blockHash: block.hash, revision, sourceDirty, rehearsal, owner, deployerCutTo, addresses, codeHashes, artifacts, hookCreationCodeMatchesArtifact: true, ...(addresses.controllerInitCode ? { controllerCreationCodeMatchesArtifact } : {}), deployment, round: { roundId, name, symbol, destroyed, mode }, params, ...(curve ? { curve } : {}), timings, rules: { minimumBuy, ticketPrice, potBalance, minimumPredeposit: 1n, timePerUnit, feeBps }, features, wiring, sourceVerification: 'Runtime matches local artifacts except immutable slots; see companion explorer verification record' }
  const frontendEnv = frontendOutput ? renderFrontendEnv(manifest, rehearsalRpc) : undefined
  for (const target of [output, frontendOutput].filter(Boolean)) fs.mkdirSync(path.dirname(target), { recursive: true })
  fs.writeFileSync(output, JSON.stringify(manifest, (_, value) => typeof value === 'bigint' ? value.toString() : value, 2) + '\n', { flag: 'wx' })
  if (frontendOutput) fs.writeFileSync(frontendOutput, frontendEnv, { flag: 'wx' })
  console.log(`Manifest written: ${output}`)
  if (frontendOutput) console.log(`Frontend review env written: ${frontendOutput}`)
}
main().catch(error => { console.error(error.message); process.exitCode = 1 })

import AltIbcoView from '../alt/ibco-view'
import { usePepeDnaVersion } from '../lib/usePepeDnaVersion'
import { capHeadroom, predepositUncapped, predepositLimit, predepositAmountAllowed, ibcoPhaseAt, ibcoEnds, greenWalletHeadroom, openPhaseLimit, openPhaseCap, greenPhaseLimit, predepositEntryIbco, predepositWithdrawable } from '../lib/predeposit'
import { usePredepositRules, usePredepositState } from '../lib/usePredepositMinimum'
import { predepositResult, type PredepositEntry } from '../lib/chainResults'
import { useConfirmedWrite } from '../lib/useConfirmedWrite'
import { useEffect, useRef, useState } from 'react'
import { useAccount } from 'wagmi'
import { controllerAbi, erc20Abi, legacyControllerAbi, stakerAbi } from '../lib/abi'
import { rpcCall } from '../lib/rpc'
import { useRpcReads } from '../lib/useRpcReads'
import { ADDRESSES, CHAIN_ID } from '../lib/config'
import { useRound, useBalances } from '../lib/useRound'
import { useNow } from '../phase/PhaseEngine'
import { parseAmountToWad, wadToExact } from '../lib/format'
import { bundledGreenlist, treeMatchesRoot } from '../lib/greenlistTrees'
import PepePicker from '../components/PepePicker'
import { useQuery } from '@tanstack/react-query'

type Step = 'idle' | 'approve' | 'tx' | 'done'


export default function Predeposit() {
  const round = useRound()
  const dnaVersion = usePepeDnaVersion(round.staker)
  const { minimum, version: predepositVersion } = usePredepositRules(round.controller)
  const [selectedPepe, setSelectedPepe] = useState<bigint | null>(null)
  const [pickerSeed, setPickerSeed] = useState(1)
  const { address, isConnected } = useAccount()
  const { mix: mixBal } = useBalances(round.token, round.mix)

  const { data: artVersion, isPending: artLoading } = useQuery({
    queryKey: ['predeposit-art-version', CHAIN_ID, round.controller],
    enabled: !!round.controller,
    queryFn: () => rpcCall(round.controller!, controllerAbi, 'PREDEPOSIT_ART_VERSION') as Promise<bigint>,
  })
  const { data: reservedPepe, refetch: refreshPepe } = useQuery({
    queryKey: ['predeposit-pepe', CHAIN_ID, round.controller, address],
    enabled: artVersion === 2n && !!address,
    queryFn: () => rpcCall(round.controller!, controllerAbi, 'predepositPepe', [address!]) as Promise<bigint>,
    refetchInterval: 6000,
  })
  const depositSession = `${address}:${round.controller}`
  const latestDepositSession = useRef(depositSession)
  latestDepositSession.current = depositSession
  useEffect(() => { setSelectedPepe(null); setStep('idle'); setError(null) }, [address, round.controller])
  const depositPepe = reservedPepe && reservedPepe > 0n ? reservedPepe : selectedPepe

  /// Era-aware predepositState + window facts, polled like every other read
  /// in this app (useReadContracts sits idle on custom chains). Legacy v2
  /// rounds decode the 7-tuple; rules v3 the 11-tuple with phase/green.
  const [nonce, setNonce] = useState(0)
  const { state: pd, facts } = usePredepositState(round.controller, 4000, nonce)
  const rules3 = pd !== undefined && pd.phase !== undefined
  // rules v4 selectors (greenPoolProjected, withdrawPredeposit) exist only on v4+ controllers
  const rules4 = typeof predepositVersion === 'bigint' && predepositVersion >= 4n
  const [depositors, setDepositors] = useState<bigint | undefined>(undefined)
  const [myDep, setMyDep] = useState<PredepositEntry | undefined>(undefined)
  const [allowance, setAllowance] = useState<bigint | undefined>(undefined)

  useEffect(() => {
    setMyDep(undefined)
    setDepositors(undefined)
    if (!round.controller) return
    let dead = false
    const entryAbi = predepositEntryIbco(predepositVersion) ? controllerAbi : legacyControllerAbi
    async function tick() {
      try {
        const [cnt, dep] = await Promise.all([
          rpcCall(round.controller!, controllerAbi, 'totalPredepositors') as Promise<bigint>,
          address
            ? rpcCall(round.controller!, entryAbi, 'predeposits', [address]).then(predepositResult)
            : Promise.resolve(undefined),
        ])
        if (dead) return
        setDepositors(cnt)
        setMyDep(dep)
      } catch {
        /* controller not resolvable yet — keep last state */
      }
    }
    tick()
    const iv = setInterval(tick, 4000)
    return () => {
      dead = true
      clearInterval(iv)
    }
  }, [round.controller, address, nonce, predepositVersion])

  /// mixETH allowance toward the controller (mix path)
  useEffect(() => {
    if (!address || !round.mix || !round.controller) {
      setAllowance(undefined)
      return
    }
    let dead = false
    async function tick() {
      try {
        const a = (await rpcCall(round.mix!, erc20Abi, 'allowance', [address, round.controller!])) as bigint
        if (!dead) setAllowance(a)
      } catch {
        /* keep last */
      }
    }
    tick()
    const iv = setInterval(tick, 4000)
    return () => {
      dead = true
      clearInterval(iv)
    }
  }, [address, round.mix, round.controller, nonce])

  /// 1s heartbeat for the countdown — shared PhaseEngine tick (B0 refactor:
  /// one app-wide heartbeat instead of a per-page setInterval)
  const nowSec = useNow()

  /// ── greenlist-IBCO (rules v3/v4) ────────────────────────────────────────
  /// Phase ends + live phase, then membership: the previous round's frozen
  /// survivor map (stakers at the freeze, rules v4). Round 1 has no
  /// greenlist at all; only a controller given a csv root by hand carries the
  /// merkle-tree path.
  const ZERO = '0x0000000000000000000000000000000000000000' as const
  const { greenEnd, openEnd } = ibcoEnds(pd?.startTime, facts?.greenSec, facts?.openSec, facts?.legacySec, pd?.greenPerWallet)
  const phaseNow = rules3 ? ibcoPhaseAt(nowSec, greenEnd, openEnd) : undefined
  /// pooled cap the open phase can reach: green is final there, so the total
  /// tops out at greenTotal + OPEN_POOL_CAP on rounds that carry the constant
  const openCap = pd ? openPhaseCap(pd.cap, pd.greenPerWallet, phaseNow === 1 ? pd.greenTotal : undefined, round.openPoolCap) : undefined
  const [prevStakerRaw, greenRootRaw] = useRpcReads([
    { to: round.controller, abi: controllerAbi, functionName: 'PREV_STAKER' },
    { to: round.controller, abi: controllerAbi, functionName: 'GREEN_ROOT' },
  ], rules3 && !!round.controller, 30000)
  const prevStaker = prevStakerRaw as `0x${string}` | undefined
  const greenRoot = greenRootRaw as `0x${string}` | undefined
  const hasPrevStaker = !!prevStaker && !/^0x0+$/.test(prevStaker)
  const [survivorRaw] = useRpcReads([
    { to: hasPrevStaker ? prevStaker : undefined, abi: stakerAbi, functionName: 'survivor', args: [address ?? ZERO] },
  ], rules3 && hasPrevStaker && !!address, 15000)
  const prevSurvivor = survivorRaw as boolean | undefined
  // rules v4 opt-out roll (own calls: a legacy round reverts on these, and a
  // revert in a batch would starve the reads above — undefined = not shown)
  const [bootRaw] = useRpcReads([
    { to: round.controller, abi: controllerAbi, functionName: 'projectedBoot' },
  ], rules3 && !!round.controller, 30000)
  const projectedBoot = bootRaw as bigint | undefined
  // rules v4: the green tranche's claim denominator incl. the rolled escrow
  // (== greenPoolMix at launch); v3 controllers revert on this selector
  const [greenPoolRaw] = useRpcReads([
    { to: round.controller, abi: controllerAbi, functionName: 'greenPoolProjected' },
  ], rules4 && !!round.controller, 30000)
  const greenPool = greenPoolRaw as bigint | undefined
  const [rideRaw] = useRpcReads([
    { to: hasPrevStaker ? prevStaker : undefined, abi: stakerAbi, functionName: 'rolledEntitlement', args: [address ?? ZERO] },
  ], rules3 && hasPrevStaker && !!address, 15000)
  const myRide = rideRaw as bigint | undefined
  const bundledTree = rules3 ? bundledGreenlist(ADDRESSES.factory) : undefined
  const activeTree = treeMatchesRoot(bundledTree, greenRoot) ? bundledTree : undefined
  const proof = address && activeTree ? activeTree.proofs[address.toLowerCase()] : undefined
  const isMember = prevSurvivor === true || proof !== undefined
  /// green-phase gates: proven member, proven outsider, or unknown (needs
  /// the tree file / the holder read to land).
  const greenGate = phaseNow === 0
    ? isMember ? 'member' as const
      : prevSurvivor === false || activeTree !== undefined ? 'closed' as const
      : 'unknown' as const
    : undefined

  const [amount, setAmount] = useState('')
  const [step, setStep] = useState<Step>('idle')
  const [error, setError] = useState<string | null>(null)
  const { writeContractAsync, writeWithApprovals } = useConfirmedWrite()

  const amountWad = parseAmountToWad(amount)
  const hasAllowance = allowance !== undefined && amountWad > 0n && allowance >= amountWad
  const balanceOk = amountWad > 0n && mixBal !== undefined && amountWad <= mixBal
  const busy = step === 'approve' || step === 'tx'

  /// per-wallet predeposit cap (0 = uncapped, e.g. mainnet profile)
  const [walletCap, setWalletCap] = useState<bigint | undefined>(undefined)
  useEffect(() => {
    setWalletCap(undefined)
    if (!round.controller) return
    let dead = false
    rpcCall(round.controller!, controllerAbi, 'PREDEPOSIT_CAP_PER_WALLET')
      .then((v) => { if (!dead) setWalletCap(v as bigint) })
      .catch(() => {})
    return () => { dead = true }
  }, [round.controller])

  const myDepAmount = myDep?.mixETHAmount ?? 0n
  const myGreen = myDep?.greenAmount ?? 0n
  const myOpen = myDepAmount - myGreen
  /// per-wallet cap of the CURRENT phase: green 500/N on the green tranche,
  /// open 10 mix priced off open-phase deposits only (green money never
  /// eats open headroom). Legacy rounds keep the packed wallet-cap slot.
  const phaseWalletHeadroom = phaseNow === 0 && pd?.greenPerWallet !== undefined
    ? greenWalletHeadroom(pd.greenPerWallet, myGreen)
    : phaseNow === 1 && pd?.openPerWallet !== undefined && pd.openPerWallet > 0n
      ? capHeadroom(myOpen, pd.openPerWallet)
      : undefined
  const walletCapExceeded = rules3
    ? phaseWalletHeadroom !== undefined && amountWad > 0n && amountWad > phaseWalletHeadroom
    : walletCap !== undefined && walletCap > 0n && amountWad > 0n && myDepAmount + amountWad > walletCap
  /// the most THIS wallet can still deposit: balance ∧ phase wallet headroom
  /// ∧ global headroom (phase 2 = window over, nothing left to commit)
  const maxDeposit = rules3 && pd
    ? mixBal === undefined || myDep === undefined
      ? undefined
      : phaseNow === 0
        ? greenPhaseLimit(mixBal, pd.total, pd.cap, pd.greenPerWallet ?? 0n, myGreen)
        : phaseNow === 1
          ? openPhaseLimit(mixBal, pd.total, openCap ?? pd.cap, pd.openPerWallet ?? 0n, myDepAmount, myGreen)
          : 0n
    : mixBal !== undefined && pd && walletCap !== undefined && myDep !== undefined
      ? predepositLimit(mixBal, pd.total, pd.cap, walletCap, myDepAmount, predepositVersion) : undefined
  const uncapped = !!pd && predepositUncapped(predepositVersion, pd.cap)
  const globalRemaining = pd && !uncapped ? capHeadroom(pd.total, openCap ?? pd.cap) : undefined
  const globalCapExceeded = globalRemaining !== undefined && amountWad > globalRemaining
  const belowMinimum = amountWad > 0n && amountWad < minimum

  /// Feature 1 (alt motion pass): the commit amount demands a pepe choice.
  /// Shows with or without a connected wallet.
  const needsPepe =
    artVersion === 2n &&
    !(reservedPepe && reservedPepe > 0n) &&
    selectedPepe === null &&
    amountWad > 0n &&
    !pd?.closed

  /// phase-aware deadline: green counts to the open window, open/legacy to
  /// the window end (rules v3; legacy rounds keep the single window)
  const mode = round.mode
  const launched = pd?.closed === true && (mode ?? 0) >= 1
  const greenLocked = greenGate !== undefined && greenGate !== 'member'
  const canSubmit =
    isConnected && !artLoading && !!round.controller && predepositAmountAllowed(amountWad, minimum, maxDeposit) && balanceOk && !walletCapExceeded && !busy && !pd?.closed && !(rules3 && phaseNow === 2) && !greenLocked && (artVersion !== 2n || (reservedPepe !== undefined && depositPepe !== null))


  async function fail(e: unknown) {
    setError(e instanceof Error ? e.message.slice(0, 140) : 'transaction failed')
    setStep('idle')
  }

  async function runDeposit() {
    if (!round.controller || !canSubmit) return
    setError(null)
    const approvals: Parameters<typeof writeWithApprovals>[1] = []
    try {
      if (!round.mix) return
      // Read at submission time: a previous deposit may have consumed the polled allowance.
      const freshAllowance = await rpcCall(round.mix, erc20Abi, 'allowance', [address!, round.controller]) as bigint
      if (latestDepositSession.current !== depositSession) return
      setAllowance(freshAllowance)
      if (artVersion === 2n && !reservedPepe && round.staker && depositPepe !== null) {
        const available = await rpcCall(round.staker, stakerAbi, 'isPepeAvailable', [depositPepe])
        if (!available) { setSelectedPepe(null); throw new Error('That Pepe was just reserved. Choose another Pepe before depositing.') }
      }
      if (freshAllowance < amountWad) {
        setStep('approve')
        approvals.push({
          address: round.mix,
          abi: erc20Abi,
          functionName: 'approve',
          args: [round.controller, amountWad],
        })
      }
      setStep('tx')
      // rules v3 routing: green phase + membership goes through the proof-
      // carrying entry points (holder-proven members pass an empty proof).
      const green = rules3 && phaseNow === 0
      await writeWithApprovals({
        address: round.controller,
        abi: controllerAbi,
        functionName: artVersion === 2n ? (green ? 'predepositGreenWithPepe' : 'predepositWithPepe') : green ? 'predepositGreen' : 'predeposit',
        args: artVersion === 2n
          ? green ? [amountWad, depositPepe!, proof ?? []] : [amountWad, depositPepe!]
          : green ? [amountWad, proof ?? []] : [amountWad],
      }, approvals)
      if (latestDepositSession.current !== depositSession) return
      if (artVersion === 2n) await refreshPepe()
      if (latestDepositSession.current !== depositSession) return
      setAllowance(undefined)
      setStep('done')
      setNonce((n) => n + 1)
    } catch (e) {
      if (latestDepositSession.current !== depositSession) return
      fail(e)
    }
  }

  async function launch() {
    if (!round.controller) return
    setError(null)
    try {
      await writeContractAsync({
        address: round.controller,
        abi: controllerAbi,
        functionName: 'launchPooledBuy',
      })
      setNonce((n) => n + 1)
    } catch (e) {
      setError(e instanceof Error ? e.message.slice(0, 140) : 'transaction failed')
    }
  }

  /// rules v4: the change-of-mind window. withdrawPredeposit refunds the full
  /// mixETH amount while predeposits are open; the share shrinks with it and
  /// the reserved pepe stays reserved, so a later deposit tops the position
  /// back up. Older controllers have no such selector.
  const [withdrawStep, setWithdrawStep] = useState<'idle' | 'tx' | 'done'>('idle')
  const canWithdraw = isConnected && !!round.controller && !!myDep && myDep.mixETHAmount > 0n && !pd?.closed && !busy && predepositWithdrawable(predepositVersion)
  async function withdraw() {
    if (!round.controller || !canWithdraw) return
    setError(null)
    try {
      setWithdrawStep('tx')
      await writeContractAsync({
        address: round.controller,
        abi: controllerAbi,
        functionName: 'withdrawPredeposit',
        args: [myDep!.mixETHAmount],
      })
      setWithdrawStep('done')
      setNonce((n) => n + 1)
    } catch (e) {
      fail(e)
      setWithdrawStep('idle')
    }
  }
  useEffect(() => {
    if (withdrawStep !== 'done') return
    setAmount('')
    const t = setTimeout(() => setWithdrawStep('idle'), 2500)
    return () => clearTimeout(t)
  }, [withdrawStep])

  useEffect(() => {
    if (step !== 'done') return
    setAmount('')
    const t = setTimeout(() => setStep('idle'), 2500)
    return () => clearTimeout(t)
  }, [step])

  const cta = !isConnected
    ? 'connect wallet'
    : greenLocked
      ? 'greenlist only'
    : rules3 && phaseNow === 2
      ? 'window over'
    : amountWad <= 0n
      ? 'enter an amount'
      : belowMinimum
        ? `this round requires at least ${wadToExact(minimum)} mixETH`
      : globalCapExceeded
        ? 'over the remaining round cap'
      : walletCapExceeded
        ? 'over the remaining wallet cap'
      : !balanceOk
        ? 'insufficient mixETH'
        : step === 'approve'
          ? 'approving…'
          : step === 'tx'
            ? 'confirm in wallet…'
            : hasAllowance
              ? `predeposit ${wadToExact(amountWad)} mixETH`
              : `approve ${wadToExact(amountWad)} mixETH`

  return <AltIbcoView
    state={pd} facts={facts} phaseNow={phaseNow} greenEnd={greenEnd} openEnd={openEnd}
    depositors={depositors} myDep={myDep}
    roundId={round.id} walletCap={walletCap}
    mixBalance={mixBal} connected={isConnected}
    dnaVersion={dnaVersion ?? 2n} pickedId={selectedPepe} reservedId={reservedPepe && reservedPepe > 0n ? reservedPepe : undefined}
    picker={<PepePicker round={round} selected={selectedPepe} onSelect={setSelectedPepe}
      seed={pickerSeed} onReroll={() => { setSelectedPepe(null); setPickerSeed(s => s + 1) }}
      disabled={busy} actionLabel="deposit" attention={needsPepe} />}
    amount={amount} amountWad={amountWad} maxDeposit={maxDeposit}
    onAmount={setAmount}
    canSubmit={canSubmit} busy={busy} stepLabel={cta} onSubmit={runDeposit} error={error}
    launched={launched} onLaunch={pd?.launchable ? launch : undefined} launchable={!!pd?.launchable}
    myClaimed={myDep?.claimed}
    projectedBoot={projectedBoot} myRide={myRide} greenPool={greenPool} poolCap={openCap}
    canWithdraw={canWithdraw || withdrawStep === 'done'} onWithdraw={withdraw} withdrawStep={withdrawStep}
  />

}

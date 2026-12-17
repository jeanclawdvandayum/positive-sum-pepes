import AltTrade from '../alt/AltTrade'
import type { BoardState } from '../pages/play/useLadderBoard'
import { Link } from 'react-router-dom'
import { usePurchaseReferral, useReferral } from './ReferralCard'
import { purchaseReferral } from '../lib/referrals'
import { minimumOutput, minimumBuyInput, assertTicketGuard } from '../lib/gameRules'
import { usePredepositRules, usePredepositState } from '../lib/usePredepositMinimum'
import { predepositLimit, predepositAmountAllowed, predepositEntryIbco, greenPhaseLimit, openPhaseLimit, openPhaseCap } from '../lib/predeposit'
import { useConfirmedWrite } from '../lib/useConfirmedWrite'
import { useEffect, useMemo, useState } from 'react'
import { useAccount } from 'wagmi'
import { useRpcReads } from '../lib/useRpcReads'
import { erc20Abi, hookAbi, controllerAbi, legacyControllerAbi, registryAbi, zapInAbi, zapOutAbi, buildPoolKey } from '../lib/abi'
import { rpcCall, rpcBatchCall } from '../lib/rpc'
import { ADDRESSES } from '../lib/config'
import { useRound, useBalances } from '../lib/useRound'
import { parseAmountToWad, wadToExact } from '../lib/format'
import { injectTime, usePhase } from '../phase/PhaseEngine'
import { quoteWithFee, type TradeQuote } from '../lib/tradeQuote'

/// mixETH-only swap card (testnet): the mock mixETH has no ETH backing, so
/// every ETH leg (zapInBuy / zapOut / zapInPredeposit) is off the table —
/// buys go buyWithMix, sells go sellToMix; predeposits use their dedicated picker page.
type Side = 'buy' | 'sell'
type Step = 'idle' | 'approve' | 'swap' | 'waiting' | 'done'

export default function SwapCard({ board }: { board?: BoardState } = {}) {
  const round = useRound()
  const { minimum: pdMinimum, version: pdVersion } = usePredepositRules(round.mode === 0 ? round.controller : undefined)
  const { zero: clockZero } = usePhase()
  const { address, isConnected } = useAccount()
  const { psp: pspBal, mix: mixBal } = useBalances(round.token, round.mix)

  const [side, setSide] = useState<Side>('buy')
  const [amount, setAmount] = useState('')
  const [slippage, setSlippage] = useState(0.01)
  const [step, setStep] = useState<Step>('idle')
  const [error, setError] = useState<string | null>(null)
  const referral = useReferral()
  const hint = usePurchaseReferral()
  const atomicPurchase = referral.version === 1n && !!referral.registry
  const buyTarget = atomicPurchase ? referral.registry! : ADDRESSES.zapIn
  const referralLoading = referral.registry === undefined || referral.version === undefined
  const referralBlocked = referralLoading || (hint > 0n && referral.attributed !== true && !atomicPurchase)
  const { writeWithApprovals } = useConfirmedWrite({ referralPurchase: { roundId: round.id, registry: referral.registry } })

  /// Flat mode = one-way exit (scoopy 2026-08-29, fix #3): buying is
  /// disabled at the hook (BuyingDisabled) — force the sell side and lock
  /// the toggle so nobody wires a doomed buy.
  useEffect(() => {
    if (round.mode === 2) setSide('sell')
    if (round.mode === 0) setSide('buy')
  }, [round.mode])

  const ZERO = '0x0000000000000000000000000000000000000000' as const
  const amountWad = parseAmountToWad(amount)
  const live = round.mode === 1 || round.mode === 2
  const predepositPhase = round.mode === 0
  /// v3 prices tickets from the live pot: the minimum IS one current ladder
  /// spot. undefined = unavailable — exposure-increasing actions stay
  /// disabled (never a 0.005 fallback); legacy rounds keep their constant.
  const minimum = minimumBuyInput(round.ticketRules, round.ticketPrice)
  /// v3 purchase routes carry the quoted ticket intent (TicketPriceMoved is
  /// the hook-side backstop). Version-gated: legacy rounds keep the old
  /// selectors and their authoritative static minimum.
  const guarded = round.ticketRules === 3n
  /// CLOCK-REDESIGN §1/§6.2: at zero the hook reverts every trade
  /// (TradingHalted) — the tabs hard-disable and the card goes deadpan.
  /// Mode stays Active until someone presses detonate, so this is the
  /// between-zero-and-boom state exactly.
  const halted = clockZero && round.mode === 1
  const pdReads = useRpcReads([
    { to: round.controller, abi: controllerAbi, functionName: 'PREDEPOSIT_CAP_PER_WALLET' },
    { to: round.controller, abi: predepositEntryIbco(pdVersion) ? controllerAbi : legacyControllerAbi, functionName: 'predeposits', args: [address ?? ZERO] },
  ], predepositPhase && !!round.controller && !!address, 4000, step === 'done' ? 1 : 0)
  const pdHook = usePredepositState(round.controller, 4000, step === 'done' ? 1 : 0)
  const pdState = pdHook.state
  const pdEntry = pdReads[1] as [bigint, ...unknown[]] | undefined
  const pdDeposit = pdEntry?.[0]
  /// rules v3/v4: the entry is a 3-tuple whose green slice is priced against
  /// the green tranche only — green money never eats open headroom (mirrors
  /// the Predeposit page's MAX). Legacy rounds keep the packed wallet-cap slot;
  /// an ibco round whose live phase is still unknown leaves the limit unset
  /// (exposure-increasing actions stay disabled until the facts load).
  const pdIbco = predepositEntryIbco(pdVersion)
  const pdGreen = pdIbco ? ((pdEntry?.[1] as bigint | undefined) ?? 0n) : 0n
  const pdWalletCap = pdReads[0] as bigint | undefined
  const pdCap = pdState?.cap ?? round.predepositCap
  /// open phase: green is final, so the pooled total tops out at
  /// greenTotal + OPEN_POOL_CAP on rounds that carry the constant
  const pdOpenCap = pdCap !== undefined
    ? openPhaseCap(pdCap, pdState?.greenPerWallet, pdState?.phase === 1 ? pdState.greenTotal : undefined, round.openPoolCap) : undefined
  const pdMax = mixBal !== undefined && pdState && pdDeposit !== undefined
    ? pdIbco
      ? pdState.phase === 0 && pdState.greenPerWallet !== undefined
        ? greenPhaseLimit(mixBal, pdState.total, pdState.cap, pdState.greenPerWallet, pdGreen)
        : pdState.phase === 1 && pdState.openPerWallet !== undefined
          ? openPhaseLimit(mixBal, pdState.total, pdOpenCap ?? pdState.cap, pdState.openPerWallet, pdDeposit, pdGreen)
          : pdState.phase === 2 ? 0n : undefined
      : pdWalletCap !== undefined
        ? predepositLimit(mixBal, pdState.total, pdState.cap, pdWalletCap, pdDeposit, pdVersion) : undefined
    : undefined
  const pdAllowed = side === 'buy' && !!pdState && !pdState.closed
    && predepositAmountAllowed(amountWad, pdMinimum, pdMax)


  /// mixETH entering the curve for this input
  const mixIn = useMemo(() => {
    if (side === 'sell') return 0n
    return amountWad
  }, [amountWad, side])

  const pspIn = side === 'sell' ? amountWad : 0n

  // Quote, fee rate and mode must describe the same input and chain snapshot.
  // The ticket price is sampled in the same batch: that exact bigint becomes
  // the guarded route's maxTicketPrice at submit.
  const quoteKey = `${round.hook}:${side}:${amountWad}:${round.mode}:${halted}`
  const [quoteState, setQuoteState] = useState<{ key: string; quote?: TradeQuote; failed?: boolean; ticketPrice?: bigint }>()
  const quote = quoteState?.key === quoteKey ? quoteState.quote : undefined
  const quoteFailed = quoteState?.key === quoteKey && quoteState.failed
  const quotedTicketPrice = quoteState?.key === quoteKey ? quoteState.ticketPrice : undefined
  const quoteRaw = quote?.output
  useEffect(() => {
    if (!round.hook || !live || halted || amountWad <= 0n ||
      (side === 'buy' && (round.mode === 2 || minimum === undefined || mixIn < minimum))) return
    let dead = false
    let timer: ReturnType<typeof setTimeout> | undefined
    let backoff = 0
    async function tick() {
      try {
        const [output, rate, mode, ticketPrice] = await rpcBatchCall(round.hook!, hookAbi, [
          { functionName: side === 'buy' ? 'getBuyOutput' : 'getSellOutput', args: [amountWad] },
          { functionName: 'swapFeeBps' },
          { functionName: 'mode' },
          { functionName: 'ticketPrice' },
        ])
        const quoted = quoteWithFee(side, amountWad, output as bigint, BigInt(rate as number), Number(mode))
        if (!dead) { setQuoteState({ key: quoteKey, quote: quoted, ticketPrice: ticketPrice as bigint }); backoff = 0 }
      } catch {
        if (!dead) {
          setQuoteState({ key: quoteKey, failed: true })
          backoff = backoff ? Math.min(backoff * 2, 60_000) : 8000
        }
      }
      if (!dead) timer = setTimeout(tick, backoff || 4000)
    }
    tick()
    return () => { dead = true; if (timer) clearTimeout(timer) }
  }, [quoteKey, round.hook, side, amountWad, mixIn, round.mode, live, halted, minimum])

  const poolKey = useMemo(
    () =>
      round.mix && round.token && round.hook
        ? buildPoolKey(round.mix, round.token, round.hook)
        : undefined,
    [round.mix, round.token, round.hook],
  )

  /// approval target + token for the current action
  const needsApproval = useMemo(() => {
    if (!address || !amountWad) return false
    return true // mix buy: approve mix to zapIn · sell: approve PSP to zapOut · predeposit: approve mix to controller
  }, [address, amountWad])

  const approveToken = side === 'sell' ? round.token : round.mix
  const approveTarget = side === 'sell'
    ? ADDRESSES.zapOut
    : predepositPhase
      ? round.controller
      : buyTarget

  const allowanceRes = useRpcReads(
    [
      { to: approveToken ?? undefined, abi: erc20Abi, functionName: 'allowance', args: [address ?? ZERO, approveTarget ?? ZERO] },
    ],
    needsApproval && !!approveToken && !!approveTarget,
  )
  const hasAllowance =
    allowanceRes[0] !== undefined &&
    (allowanceRes[0] as bigint) >= (side === 'sell' ? pspIn : mixIn)

  // AUD-5: the hook already returns POST-FEE outputs. A failed fresh quote
  // must abort; never silently fall back to zero protection or a stale quote.
  async function freshMinOut(): Promise<bigint> {
    if (!round.hook) throw new Error('Round is unavailable.')
    const q = await rpcCall(round.hook, hookAbi,
      side === 'buy' ? 'getBuyOutput' : 'getSellOutput',
      [side === 'buy' ? mixIn : pspIn]) as bigint
    return minimumOutput(q, Math.round(slippage * 10_000))
  }

  const payBalance = side === 'buy' ? mixBal : pspBal
  const payBalanceOk = payBalance === undefined || amountWad <= payBalance

  async function run() {
    setError(null)
    if (!address || !poolKey || busy || predepositPhase) return
    if (side === 'buy' && !predepositPhase && referralBlocked) { setError('Referral purchases require the updated round contracts.'); return }
    if (predepositPhase && !pdAllowed) { setError('Check the exact remaining cap and this round’s deposit rules.'); return }
    if (side === 'buy' && !predepositPhase && minimum === undefined) {
      setError('The current ticket price is unavailable. Refresh and try again.')
      return
    }
    if (side === 'buy' && !predepositPhase && minimum !== undefined && mixIn < minimum) {
      setError(`Minimum purchase is ${wadToExact(minimum)} mixETH.`)
      return
    }
    setStep('waiting') // lock the action before the fresh allowance RPC
    const approvals: Parameters<typeof writeWithApprovals>[1] = []
    try {
      // active trading
      if (side === 'buy') {
        const referrerNftId = purchaseReferral(hint, referral.attributed)
        // The spender changes on upgraded rounds; never reuse a cached zap allowance.
        const currentAllowance = await rpcCall(round.mix!, erc20Abi, 'allowance', [address, buyTarget]) as bigint
        if (currentAllowance < mixIn) {
          setStep('approve')
          approvals.push({
            address: round.mix!,
            abi: erc20Abi,
            functionName: 'approve',
            args: [buyTarget, mixIn],
          })
        }
        setStep('swap')
        const output = await freshMinOut()
        const deadline = BigInt(Math.floor(Date.now() / 1000) + 600)
        // The quoted ticket price travels with the guarded purchase; a price
        // rise past it reverts (TicketPriceMoved) before any mixETH moves.
        const maxTicketPrice = guarded ? quotedTicketPrice : undefined
        if (guarded) assertTicketGuard(maxTicketPrice, round.ticketPrice)
        if (atomicPurchase) {
          if (guarded) {
            await writeWithApprovals({
              address: buyTarget, abi: registryAbi, functionName: 'buyWithMixGuarded',
              args: [poolKey, mixIn, output, deadline, referrerNftId, maxTicketPrice!],
            }, approvals)
          } else {
            await writeWithApprovals({
              address: buyTarget, abi: registryAbi, functionName: 'buyWithMix',
              args: [poolKey, mixIn, output, deadline, referrerNftId],
            }, approvals)
          }
        } else if (guarded) {
          await writeWithApprovals({
            address: buyTarget, abi: zapInAbi, functionName: 'buyWithMixGuarded',
            args: [poolKey, mixIn, output, deadline, maxTicketPrice!],
          }, approvals)
        } else {
          await writeWithApprovals({
            address: buyTarget, abi: zapInAbi, functionName: 'buyWithMix',
            args: [poolKey, mixIn, output, deadline],
          }, approvals)
        }
        setStep('done')
        // The chain receipt is confirmed. Only animate the actual capped extension.
        if (round.hook) {
          const deadline = await rpcCall(round.hook, hookAbi, 'detonationAt').catch(() => undefined) as bigint | undefined
          if (deadline !== undefined && round.detonationAt !== undefined) {
            const added = deadline - round.detonationAt
            if (added > 0n) injectTime(Number(added) * 1000)
          }
        }
        return
      }
      // sell
      if (!hasAllowance) {
        setStep('approve')
        approvals.push({
          address: round.token!,
          abi: erc20Abi,
          functionName: 'approve',
          args: [ADDRESSES.zapOut, pspIn],
        })
      }
      setStep('swap')
      await writeWithApprovals({
        address: ADDRESSES.zapOut,
        abi: zapOutAbi,
        functionName: 'sellToMix',
        args: [poolKey, pspIn, await freshMinOut(), BigInt(Math.floor(Date.now() / 1000) + 600)],
      }, approvals)
      setStep('done')
    } catch (e) {
      setError(e instanceof Error ? e.message.slice(0, 140) : 'transaction failed')
      setStep('idle')
    }
  }

  useEffect(() => {
    if (step === 'done') {
      setAmount('')
      const t = setTimeout(() => setStep('idle'), 2500)
      return () => clearTimeout(t)
    }
  }, [step])

  const busy = step === 'approve' || step === 'swap' || step === 'waiting'
  const buyDisabled = busy || halted || (round.mode !== 0 && round.mode !== 1)
  const sellDisabled = busy || halted || !live

  function changeSide(next: Side) {
    if (next === side || (next === 'buy' ? buyDisabled : sellDisabled)) return
    setSide(next)
    // The input token changes too; never reinterpret a mixETH amount as PSP.
    setAmount('')
    setQuoteState(undefined)
    setError(null)
    setStep('idle')
  }

  const canSubmit =
    isConnected && !!poolKey && !(side === 'buy' && !predepositPhase && referralBlocked) && amountWad > 0n &&
    (predepositPhase
      ? pdAllowed
      : side !== 'buy' || (minimum !== undefined && mixIn >= minimum)) &&
    (predepositPhase || (quoteRaw ?? 0n) > 0n) && payBalanceOk && !busy && !halted && (live || predepositPhase)

  const cta = !isConnected
    ? 'connect wallet'
    : !amountWad
      ? 'enter an amount'
      : !payBalanceOk
        ? `insufficient ${side === 'buy' ? 'mixETH' : 'PSP'}`
        : side === 'buy' && !predepositPhase && minimum === undefined
          ? 'ticket price unavailable — refresh'
          : predepositPhase
          ? amountWad < pdMinimum ? `this round requires ${wadToExact(pdMinimum)} mixETH`
            : pdMax !== undefined && amountWad > pdMax ? 'over the remaining cap'
            : hasAllowance
            ? `predeposit ${wadToExact(mixIn)} mixETH`
            : `approve ${wadToExact(mixIn)} mixETH`
          : step === 'approve'
            ? 'approving…'
            : needsApproval && !hasAllowance
              ? `approve ${side === 'sell' ? 'PSP' : 'mixETH'}`
              : side === 'buy'
                ? 'buy PSP'
                : 'sell for mixETH'

  if (predepositPhase) return (
    <div className="rounded-xl border border-line bg-bg-1 p-5 font-body">
      <h2 className="font-display text-lg">predeposit</h2>
      <p className="mt-2 text-sm text-text-lo">pick your pepe and join the pooled first buy.</p>
      <Link className="mt-4 block rounded-lg bg-pepe p-3 text-center font-bold text-bg-0" to="/predeposit">choose your pepe &amp; deposit</Link>
    </div>
  )

  return <AltTrade
    side={side} amount={amount} setAmount={setAmount} changeSide={changeSide}
    busy={busy} buyDisabled={!!buyDisabled} balance={payBalance} quote={quote}
    quoteRaw={quoteRaw} quoteFailed={!!quoteFailed} slippage={slippage} setSlippage={setSlippage}
    canSubmit={canSubmit} cta={cta} run={run} error={error} board={board}
  />
}

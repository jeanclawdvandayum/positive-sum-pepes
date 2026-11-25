import AltGraveyardView from '../alt/grave-view'
import GravePositionDetails from '../alt/GravePositionDetails'
import { usePepeDnaVersion } from '../lib/usePepeDnaVersion'
import { useConfirmedWrite } from '../lib/useConfirmedWrite'
import { useMemo, useState } from 'react'
import { useAccount } from 'wagmi'
import { rpcCall } from '../lib/rpc'
import { erc20Abi, hookAbi, stakerAbi, controllerAbi, graveZapAbi } from '../lib/abi'
import { ADDRESSES } from '../lib/config'
import { fmtAmount, fmtPrice, fmtPepeId, fmtCountdown } from '../lib/format'
import { useNow } from '../phase/PhaseEngine'
import { useGraveyard, type GraveyardRound } from './play/useGraveyard'
import { PlayStyles } from './play/PlayStyles'
import HallOfDetonations from './graveyard/HallOfDetonations'
import ReferralRewards from '../components/ReferralRewards'

import { usePepeDna } from '../lib/usePepeDna'
import { renderPepeSvg } from '../lib/pepeRender'

function GraveyardArt({ staker, id }: { staker?: `0x${string}`; id: bigint }) {
  const version = usePepeDnaVersion(staker)
  const { data: dna, isError } = usePepeDna(staker, id)
  const svg = useMemo(() => dna === undefined || version === undefined ? undefined : renderPepeSvg(dna, version), [dna, version])
  return svg ? <div role="img" aria-label={`pepe ${id}`} className="aspect-square overflow-hidden rounded-lg [&>svg]:h-full [&>svg]:w-full" dangerouslySetInnerHTML={{ __html: svg }} />
    : <div className="flex aspect-square items-center justify-center text-xs text-text-lo">{isError ? 'pepe image unavailable' : 'loading pepe…'}</div>
}

type RedeemStep = 'idle' | 'approve' | 'redeem' | 'done'
type Write = Parameters<typeof useConfirmedWrite> extends never ? never : Parameters<ReturnType<typeof useConfirmedWrite>['writeWithApprovals']>[0]

function Card({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col rounded-xl border border-line bg-bg-1 p-5">
      <h3 className="font-display text-lg text-text-hi">{title}</h3>
      {children}
    </div>
  )
}

function DeadRoundCard({ round }: { round: GraveyardRound }) {
  const { address, isConnected } = useAccount()
  const { writeContractAsync, writeWithApprovals } = useConfirmedWrite({ exitRoundId: round.roundId })
  // A late claim hatches in the dead round's staker; the alt FX reveals that mint.
  const dnaVersion = usePepeDnaVersion(round.staker)
  const hatchFx = round.staker && dnaVersion !== undefined ? { hatch: { staker: round.staker, dnaVersion } } : {}
  const [claiming, setClaiming] = useState(false)
  const [exiting, setExiting] = useState<'idle' | 'sign' | 'done'>('idle')
  const [exitParkedErr, setExitParkedErr] = useState<string | null>(null)
  const [redeemStep, setRedeemStep] = useState<RedeemStep>('idle')
  const [redeemErr, setRedeemErr] = useState<string | null>(null)
  const [unlocking, setUnlocking] = useState<Set<string>>(new Set())
  const [unlockErr, setUnlockErr] = useState<string | null>(null)

  const perPsp =
    round.reserve !== 0n && round.supply !== 0n
      ? (round.reserve * 10n ** 18n) / round.supply
      : undefined
  const estOut =
    round.pspBal > 0n && round.supply > 0n
      ? (round.pspBal * round.reserve) / round.supply
      : undefined
  const redeemable = round.pspBal > 0n
  const needsAllowance = redeemable && round.pspAllowance < round.pspBal
  // rules v4 opt-out roll: what this wallet's idle capital is worth in the
  // successor, and what a parked exit pays (flat-curve redemption, fees on top)
  const nextRound = (round.roundId + 1n).toString()
  const rides = round.ridesMix ?? 0n
  const parked = round.parkedShare ?? 0n
  const parkedMix = perPsp !== undefined ? (parked * perPsp) / 10n ** 18n : undefined
  const parkedExit = round.exitOpen && parked > 0n
  // rules v4 post-detonation clock: cooldown → freezeSurvivors → spawn → sweep
  const now = useNow()
  const cooldownLeft = round.exitOpen === true && round.survivorsFrozen === false && round.cooldownEnd !== undefined
    ? Math.max(0, Number(round.cooldownEnd - BigInt(now))) : undefined
  const inCooldown = cooldownLeft !== undefined && cooldownLeft > 0
  const survivorLine = round.survivor === true
    ? `your staked pepes are on round ${nextRound}'s greenlist`
    : round.survivor === false ? `none of your pepes are on round ${nextRound}'s greenlist` : null

  async function redeem() {
    if (!round.hook || !address || round.pspBal <= 0n) return
    setRedeemErr(null)
    try {
      if (needsAllowance) {
        setRedeemStep('approve')
        await writeContractAsync({
          address: round.token, abi: erc20Abi, functionName: 'approve',
          args: [round.hook, round.pspBal],
        })
      }
      setRedeemStep('redeem')
      await writeContractAsync({
        address: round.hook, abi: hookAbi, functionName: 'redeemBacking',
        args: [round.pspBal],
      })
      setRedeemStep('done')
    } catch (e) {
      setRedeemErr(e instanceof Error ? e.message.slice(0, 140) : 'redemption failed')
      setRedeemStep('idle')
    }
  }

  async function unlock(pepeId: bigint, amount: bigint) {
    if (!round.staker) return
    const key = pepeId.toString()
    setUnlockErr(null)
    setUnlocking((s) => new Set(s).add(key))
    try {
      await writeContractAsync({
        address: round.staker, abi: stakerAbi, functionName: amount > 0n ? 'withdraw' : 'claimFees', args: [pepeId],
      })
    } catch {
      setUnlockErr(amount > 0n ? 'Unlock failed. Please try again.' : 'Fee claim failed. Your fees remain claimable.')
    } finally {
      setUnlocking((s) => { const n = new Set(s); n.delete(key); return n })
    }
  }

  // ── one-tx exit (PSPGraveZap): pot claim + fee claim + unlock + fee-free
  //    redemption, all in a single transaction. Hidden until the zap is
  //    deployed (VITE_GRAVE_ZAP) and there is something to exit.
  const GZ = ADDRESSES.graveZap
  // rules v4: once the roll swept, staked principal is gone (withdraw reverts
  // RolledAway) — only fees, the pot and wallet PSP are left to exit
  const swept = round.rollSwept === true
  const staked = round.positions.filter(p => p.amount > 0n && !swept)
  // withdrawn husks can still hold deferred fees — they cannot ride the zap
  // (withdrawFor reverts on zero principal), so their claim runs first
  const husks = round.positions.filter(p => p.amount === 0n && p.pendingFees > 0n)
  const unlockY = staked.reduce((s, p) => s + p.amount, 0n)
  const feesDue = round.positions.reduce((s, p) => s + p.pendingFees, 0n)
  const claimX = round.claimablePot + feesDue
  const convertP = unlockY + round.pspBal
  const mixZ = convertP > 0n && round.supply > 0n
    ? (convertP * round.reserve) / round.supply
    : 0n
  const exitLine = [
    ...(claimX > 0n ? [`claim ${fmtAmount(claimX)} mixETH`] : []),
    ...(unlockY > 0n ? [`unlock ${fmtAmount(unlockY)} PSP`] : []),
    ...(convertP > 0n ? [`convert ${fmtAmount(convertP)} PSP → ${fmtAmount(mixZ)} mixETH`] : []),
  ].join(' · ')
  const exitReady = GZ !== '0x' && !!round.staker && !!round.hook && isConnected && (claimX > 0n || convertP > 0n)
  const [exitStep, setExitStep] = useState<'idle' | 'sign' | 'done'>('idle')
  const [exitErr, setExitErr] = useState<string | null>(null)

  async function exitRound() {
    if (!round.staker || !round.hook || !exitReady) return
    setExitErr(null); setExitStep('sign')
    try {
      const action: Write = {
        address: GZ, abi: graveZapAbi, functionName: 'exit',
        args: [round.hook, round.staker, staked.map(p => p.id), convertP, mixZ,
               BigInt(Math.floor(Date.now() / 1000) + 600)],
      }
    // fresh at click time (a cached hook read could be as stale as the
    // allowance problem it prevents): ask the chain what it already holds
    const [operatorHeld, allowanceHeld] = await Promise.all([
      rpcCall(round.staker, stakerAbi, 'isApprovedForAll', [address, GZ]) as Promise<boolean>,
      rpcCall(round.token, erc20Abi, 'allowance', [address, GZ]) as Promise<bigint>,
    ])
      const approvals: Write[] = [
        ...(husks.length > 0n ? [{ address: round.staker, abi: stakerAbi, functionName: 'claimAllTo', args: [husks.map(p => p.id), address] } as Write] : []),
        ...(operatorHeld ? [] : [{ address: round.staker, abi: stakerAbi, functionName: 'setApprovalForAll', args: [GZ, true] } as Write]),
        // exact-amount approvals went stale between legs (balance moves on
        // every poll); a per-round max keeps retries idempotent
        ...(convertP > 0n && allowanceHeld < convertP ? [{ address: round.token, abi: erc20Abi, functionName: 'approve', args: [GZ, 2n ** 256n - 1n] } as Write] : []),
      ]
      await writeWithApprovals(action, approvals)
      setExitStep('done')
    } catch (e) {
      setExitErr(e instanceof Error ? e.message.slice(0, 160) : 'exit failed. your positions are unchanged.')
      setExitStep('idle')
    }
  }


  return (
    <div className="rounded-xl border border-line bg-bg-1">
      <div className="flex flex-wrap items-baseline justify-between gap-2 border-b border-line p-5">
        <div className="flex min-w-0 flex-wrap items-center gap-3">
          <h2 className="font-display text-xl text-text-hi">{round.name} · round {round.roundId.toString()}</h2>
        </div>
        {perPsp !== undefined && (
          <p className="text-xs text-text-lo">
            backing per PSP: <span className="tabular font-data text-text-hi">{fmtPrice(perPsp)}</span> mix / psp
          </p>
        )}
      </div>

      {round.unclaimedPredeposit && round.claimsOpen === true && (
        <button className="m-4 rounded border border-line px-4 py-2" disabled={claiming} onClick={async () => {
          setClaiming(true); setRedeemErr(null)
          try { await writeContractAsync({ address: round.controller, abi: controllerAbi, functionName: 'claimPredepositPSP' }, false, hatchFx) }
          catch (e) { setRedeemErr(e instanceof Error ? e.message : 'Predeposit claim failed') }
          finally { setClaiming(false) }
        }}>{claiming ? 'claiming…' : inCooldown ? `claim your predeposit position before the survivor list freezes (${fmtCountdown(cooldownLeft ?? 0)})` : 'claim your predeposit position, then unlock below'}</button>
      )}
      {round.unclaimedPredeposit && round.claimsOpen === false && !round.rollSwept && (
        <p className="m-4 rounded border border-line bg-bg-2 p-4 text-xs leading-relaxed text-text-lo">
          the survivor list is frozen: your unclaimed pooled-buy share rides round {nextRound} by default. exit your parked share below to opt out.
        </p>
      )}
      {round.exitOpen && (
        <div className="m-4 rounded-xl border border-line bg-bg-2 p-4 text-xs leading-relaxed text-text-lo">
          {inCooldown && (
            <p className="mb-2">
              cooldown: the survivor list freezes in <span className="tabular font-data text-text-hi">{fmtCountdown(cooldownLeft ?? 0)}</span>.
              {survivorLine ? ` ${survivorLine}; withdrawing staked PSP before the freeze takes it off.` : ''} exits stay open until round {nextRound} launches.
            </p>
          )}
          {round.survivorsFrozen === true && (
            <p className="mb-2">survivor list frozen. {survivorLine ? `${survivorLine}.` : ''} exits stay open until round {nextRound} launches.</p>
          )}
          {rides > 0n ? (
            <p>
              idle capital rides round {nextRound} by default: about <span className="tabular font-data text-text-hi">{fmtAmount(rides)} mixETH</span> of yours
              {' '}(staked PSP + your unclaimed pooled-buy share) joins the next round's greenlist tranche when it launches.
              {parked > 0n ? ' withdraw staked PSP below or exit your parked share to opt out.' : ' withdraw staked PSP below to opt out.'}
            </p>
          ) : (
            <p>idle capital rides round {nextRound} by default. nothing of yours rolls.</p>
          )}
          {parkedExit && (
            <button
              className="st-btn mt-3 w-full text-xs"
              disabled={exiting === 'sign'}
              data-pending={exiting === 'sign' || undefined}
              onClick={async () => {
                setExitParkedErr(null); setExiting('sign')
                try {
                  await writeContractAsync({ address: round.controller, abi: controllerAbi, functionName: 'exitParkedShare' }, false, hatchFx)
                  setExiting('done')
                } catch (e) {
                  setExitParkedErr(e instanceof Error ? e.message.slice(0, 140) : 'Parked exit failed. Your share still rides.')
                  setExiting('idle')
                }
              }}
            >
              {exiting === 'sign' ? 'exiting…' : exiting === 'done' ? '✓ exited the roll' : `exit parked share for ≈${parkedMix !== undefined ? fmtAmount(parkedMix) : '…'} mixETH + fees (stay out of round ${nextRound})`}
            </button>
          )}
          {exitParkedErr && <p role="alert" className="mt-2 break-words text-xs text-phase-critical">{exitParkedErr}</p>}
        </div>
      )}
      {round.rollSwept && rides > 0n && (
        <p className="m-4 rounded border border-line bg-bg-2 p-4 text-xs leading-relaxed text-text-lo">
          your idle capital rode into round {nextRound}: <span className="tabular font-data text-text-hi">{fmtAmount(rides)} mixETH</span> joined its greenlist tranche. claim it there.
        </p>
      )}
      {round.claimablePot > 0n && (
        <button className="m-4 rounded border border-line px-4 py-2" disabled={claiming} onClick={async () => {
          setClaiming(true); setRedeemErr(null)
          try { await writeContractAsync({ address: round.hook, abi: hookAbi, functionName: 'claimPot' }, false, { victory: { roundId: round.roundId, roundName: round.name, staker: round.staker } }) }
          catch (e) { setRedeemErr(e instanceof Error ? e.message : 'Pot claim failed') }
          finally { setClaiming(false) }
        }}>{claiming ? 'claiming…' : `claim ${fmtAmount(round.claimablePot)} mixETH ladder winnings`}</button>
      )}
      {exitReady && (
        <div className="m-4 rounded-xl border border-line bg-bg-2 p-4">
          <p className="text-xs leading-relaxed text-text-lo">
            {exitLine} — all in one transaction. approvals are bundled: atomic wallets sign once.
          </p>
          <button
            className="st-btn mt-3 w-full text-xs"
            disabled={exitStep === 'sign'}
            data-pending={exitStep === 'sign' || undefined}
            onClick={() => { void exitRound() }}
          >
            {exitStep === 'sign' ? 'exiting…' : exitStep === 'done' ? '✓ exited' : 'exit round — one transaction'}
          </button>
          {exitErr && <p role="alert" className="mt-2 break-words text-xs text-phase-critical">{exitErr}</p>}
        </div>
      )}
      <ReferralRewards roundId={round.roundId} className="mx-5 mt-4" />
      <div className="grid grid-cols-1 gap-4 p-5 md:grid-cols-2">
        <Card title="redeem your psp">
          <p className="mt-1 text-xs text-text-lo">
            burn round-{round.roundId.toString()} PSP for its share of this round’s remaining mixETH. payouts are rounded down; the remainder stays in the reserves.
          </p>
          <div className="mt-3 flex items-baseline justify-between text-sm">
            <span className="text-text-lo">your balance</span>
            <span className="tabular font-data text-text-hi">
              {round.pspBal === 0n ? '—' : `${fmtAmount(round.pspBal)} PSP`}
            </span>
          </div>
          <div className="mt-1 flex items-baseline justify-between text-sm">
            <span className="text-text-lo">redeems for</span>
            <span className="tabular font-data text-text-hi">
              {estOut === undefined ? '—' : `${fmtAmount(estOut)} mixETH`}
            </span>
          </div>
          <div className="mt-auto pt-4">
            {!isConnected ? (
              <p className="text-xs text-text-lo">connect wallet to check.</p>
            ) : !redeemable ? (
              <p className="text-xs text-text-lo">your wallet holds 0 PSP from this round.</p>
            ) : (
              <button
                onClick={redeem}
                disabled={redeemStep !== 'idle' && redeemStep !== 'done'}
                data-pending={(redeemStep === 'approve' || redeemStep === 'redeem') || undefined}
                className="relative w-full overflow-hidden rounded-xl border border-line bg-bg-2 px-5 py-2.5 font-semibold text-text-hi transition hover:border-accent disabled:cursor-wait"
              >
                <span className="pl-btn-fill" aria-hidden="true" />
                <span className="relative">
                  {redeemStep === 'approve' ? 'approving…' : redeemStep === 'redeem' ? 'redeeming…' : redeemStep === 'done' ? '✓ redeemed' : needsAllowance ? `approve ${fmtAmount(round.pspBal)} PSP` : `redeem ${fmtAmount(round.pspBal)} PSP`}
                </span>
              </button>
            )}
            {redeemErr && <p className="mt-2 break-words text-xs text-phase-critical">{redeemErr}</p>}
          </div>
        </Card>

        <div className="grave-positions flex min-w-0 flex-col gap-4">
          {[{ title: 'lePSP positions', positions: round.positions.filter(p => p.amount > 0n) },
            { title: 'dead pepe collection', positions: round.positions.filter(p => p.amount === 0n) }].map(group => (
            <Card key={group.title} title={group.title}>
              <p className="mt-1 text-xs text-text-lo">{group.title === 'lePSP positions'
                ? (swept
                  ? `this round’s locked PSP rode into round ${(round.roundId + 1n).toString()} at its launch. earned mixETH stays claimable here.`
                  : 'unlock your PSP and redeem it above. earned mixETH stays claimable after detonation.')
                : 'unlocked, still yours. these pepes carry the scars of past rounds.'}</p>
              {group.positions.length === 0 ? <p className="mt-4 text-xs text-text-lo">{!isConnected ? 'connect wallet to see your pepes.' : 'your collection is empty for this round.'}</p> : (
                <ul className="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
                  {group.positions.map(pos => {
                    const busy = unlocking.has(pos.id.toString())
                    return <li key={pos.id.toString()} className="min-w-0 rounded-lg border border-line bg-bg-2 p-3 text-sm">
                      <GraveyardArt staker={round.staker} id={pos.id} />
                      <p className="mt-2 truncate font-data" title={pos.id.toString()}>pepe #{fmtPepeId(pos.id)}</p>
                      {pos.amount > 0n && <p className="mt-1 text-xs text-text-lo">{swept ? `rode into round ${(round.roundId + 1n).toString()}` : `${fmtAmount(pos.amount)} lePSP`}</p>}
                      {pos.pendingFees > 0n && <button disabled={busy} onClick={() => unlock(pos.id, 0n)} className="mt-3 w-full rounded-lg border border-line bg-bg-1 px-3 py-2 text-xs font-semibold hover:border-accent disabled:opacity-50">
                        {busy ? 'confirming…' : `claim ${fmtAmount(pos.pendingFees)} mixETH`}
                      </button>}
                      {pos.amount > 0n && !swept && <button disabled={busy} onClick={() => unlock(pos.id, pos.amount)} className="mt-2 w-full rounded-lg border border-line bg-bg-1 px-3 py-2 text-xs font-semibold hover:border-accent disabled:opacity-50">
                        {busy ? 'confirming…' : 'unlock PSP'}
                      </button>}
                      <GravePositionDetails round={round} id={pos.id} amount={pos.amount}/>
                    </li>
                  })}
                </ul>
              )}
            </Card>
          ))}
          {unlockErr && <p role="alert" className="text-xs text-phase-critical">{unlockErr}</p>}
        </div>
      </div>

      <p className="border-t border-line px-5 py-3 text-center text-xs text-text-lo">
        take your time. redemption, withdrawals and claims stay open.
      </p>
    </div>
  )
}

export default function Graveyard({ variant }: { variant?: 'alt' } = {}) {
  const { rounds, checked, error } = useGraveyard()
  const { isConnected } = useAccount()

  if (variant === 'alt') return <AltGraveyardView rounds={rounds} checked={checked} error={error} connected={isConnected} />

  return (
    <div className="pl-page font-body text-text-hi">
      <PlayStyles />
      <div className="mt-4">
        <h1 className="font-display text-3xl text-text-hi">the graveyard</h1>
        <p className="mt-2 max-w-xl text-sm leading-relaxed text-text-lo">
          even a dead round has receipts. claim ladder winnings, withdraw old stakes, and redeem PSP for its share of that round’s remaining mixETH. payouts are rounded down and can be worth less than you paid.
        </p>
      </div>
      <div className="mt-6 flex flex-col gap-6">
        {error && <p role="alert" className="text-phase-critical">{error}</p>}
        <HallOfDetonations rounds={rounds} checked={checked} connected={isConnected} />
        {checked && rounds.map((r) => <DeadRoundCard key={r.roundId.toString()} round={r} />)}
        {!isConnected && checked && rounds.length > 0 && (
          <p className="text-xs text-text-lo">connect your wallet to see your positions per round.</p>
        )}
      </div>
    </div>
  )
}

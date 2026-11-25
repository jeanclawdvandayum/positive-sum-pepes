import { rpcCall } from '../../lib/rpc'
import { useConfirmedWrite } from '../../lib/useConfirmedWrite'
import { useEffect, useState } from 'react'

import { factoryAbi, stakerAbi } from '../../lib/abi'
import { rebirthStep, cooldownRemainingSec } from '../../lib/lifecycle'
import { fmtCountdown } from '../../lib/format'

type Phase = 'idle' | 'checking' | 'freezing' | 'reserving' | 'birthing' | 'done'

/// SpawnRoundPanel — the permissionless rebirth flow for capped chains.
/// rules v4 chains detonation → cooldown → freezeSurvivors (staker, one tx) →
/// reserveSpawn → three birthStep txs; a round whose staker predates the
/// cooldown skips the freeze. Anyone can call every step (the contracts care
/// only about round state); a retry resumes whatever the chain already holds.
export default function SpawnRoundPanel({
  factory,
  staker,
  destroyedRoundId,
  flatTime,
  cooldownDuration,
  survivorsFrozen,
  survivorCount,
}: {
  factory: `0x${string}`
  staker: `0x${string}` | undefined
  destroyedRoundId: bigint
  flatTime: bigint | undefined
  cooldownDuration: bigint | undefined
  survivorsFrozen: boolean | undefined
  survivorCount: bigint | undefined
}) {
  const { writeContractAsync } = useConfirmedWrite()
  const [step, setStep] = useState<Phase>('idle')
  const [err, setErr] = useState<string | null>(null)
  const [now, setNow] = useState(() => BigInt(Math.floor(Date.now() / 1000)))

  const gated = staker !== undefined && cooldownDuration !== undefined
  const cooldown = gated ? cooldownRemainingSec({ flatTime, cooldownDuration, survivorsFrozen, rollSwept: false, now }) : undefined
  useEffect(() => {
    if (cooldown === undefined) return
    const timer = setInterval(() => setNow(BigInt(Math.floor(Date.now() / 1000))), 1000)
    return () => clearInterval(timer)
  }, [cooldown === undefined])

  if (!factory || destroyedRoundId === undefined) return null
  const nextId = destroyedRoundId + 1n
  const survivorText = survivorCount === undefined ? '' : `${survivorCount.toString()} ${survivorCount === 1n ? 'wallet holds' : 'wallets hold'} staked principal`

  async function spawn() {
    if (step !== 'idle') return
    setStep('checking')
    setErr(null)
    try {
      if (gated && staker) {
        let frozen = await rpcCall(staker, stakerAbi, 'survivorsFrozen') as boolean
        if (!frozen) {
          setStep('freezing')
          try {
            await writeContractAsync({ address: staker, abi: stakerAbi, functionName: 'freezeSurvivors', gas: 3_000_000n })
            frozen = true
          } catch (error) {
            if (!(await rpcCall(staker, stakerAbi, 'survivorsFrozen') as boolean)) throw error
          }
        }
        setStep('checking')
        if (!frozen) throw new Error('Survivor list is not frozen yet. Retry to freeze it.')
      }
      for (let attempt = 0; attempt < 6; attempt++) {
        const current = await rpcCall(factory, factoryAbi, 'currentRoundId') as bigint
        if (current > destroyedRoundId) { setStep('done'); return }
        if (current !== destroyedRoundId) throw new Error('Round data changed. Wait for the page to refresh before retrying.')
        const active = await rpcCall(factory, factoryAbi, 'reservationActive') as boolean
        const phase = active ? Number(await rpcCall(factory, factoryAbi, 'reservationPhase')) : 0
        setStep(active ? 'birthing' : 'reserving')
        try {
          await writeContractAsync({
            address: factory, abi: factoryAbi,
            functionName: active ? 'birthStep' : 'reserveSpawn',
            args: active ? [] : [destroyedRoundId],
            gas: 12_000_000n,
          })
        } catch (error) {
          // Another caller may have completed this step while our wallet was open.
          const next = await rpcCall(factory, factoryAbi, 'currentRoundId') as bigint
          const nowActive = await rpcCall(factory, factoryAbi, 'reservationActive') as boolean
          const nowPhase = nowActive ? Number(await rpcCall(factory, factoryAbi, 'reservationPhase')) : 0
          if (next > current || active !== nowActive || nowPhase !== phase) continue
          throw error
        }
      }
      const current = await rpcCall(factory, factoryAbi, 'currentRoundId') as bigint
      if (current <= destroyedRoundId) throw new Error('Birth is unfinished. Retry to resume the current step.')
      setStep('done')
    } catch (e) {
      setErr(e instanceof Error ? e.message.slice(0, 160) : 'spawn failed — retry to resume from chain state')
      setStep('idle')
    }
  }

  if (step === 'done') return null

  const link = rebirthStep({ flatTime, cooldownDuration, survivorsFrozen, rollSwept: false, now })
  const intro = !gated
    ? 'the detonation flattened round ' + destroyedRoundId?.toString() + ' and opened every lock. the successor needs a reservation and three birth steps. anyone can complete them; retrying resumes the unfinished step.'
    : link === 'cooldown'
      ? 'round ' + destroyedRoundId?.toString() + ' is flat. every wallet still holding staked principal is on round ' + nextId.toString() + "'s greenlist; the list freezes when the cooldown ends in " + fmtCountdown(Number(cooldown ?? 0n)) + '. withdrawing a staked pepe before then takes it off the list.'
      : link === 'freeze'
        ? 'the cooldown is over. ' + (survivorText ? survivorText + ' — ' : '') + 'anyone can freeze the list into round ' + nextId.toString() + "'s greenlist, then reserve the successor and run its three birth steps."
        : 'survivors frozen' + (survivorCount === undefined ? '' : ': ' + survivorCount.toString() + ' wallets on round ' + nextId.toString() + "'s greenlist") + '. the successor needs a reservation and three birth steps. anyone can complete them; retrying resumes the unfinished step.'

  return (
    <section aria-label="spawn next round" className="mt-4">
      <div className="rounded-xl border border-line bg-bg-1 p-5">
        <div className="flex flex-wrap items-center gap-3">
          <h2 className="font-display text-xl text-text-hi">another round of frog business · {nextId.toString()}</h2>
        </div>
        <p className="mt-2 max-w-lg text-sm leading-relaxed text-text-lo">{intro}</p>
        {err && <p className="mt-2 break-words text-xs text-phase-critical">{err}</p>}
        <button
          onClick={spawn}
          disabled={step !== 'idle' || link === 'cooldown'}
          data-pending={step !== 'idle' || undefined}
          className="tx-action relative mt-4 w-full overflow-hidden rounded-xl border border-line bg-bg-2 px-5 py-3 font-semibold text-text-hi transition hover:border-accent disabled:cursor-wait"
        >
          <span className="pl-btn-fill" aria-hidden="true" />
          <span className="relative">
            {link === 'cooldown' && step === 'idle'
              ? 'cooldown · survivors freeze in ' + fmtCountdown(Number(cooldown ?? 0n))
              : step === 'checking' ? 'checking round state…' : step === 'freezing' ? 'freezing the survivor list…' : step === 'reserving' ? 'reserving the next round…' : step === 'birthing' ? 'creating the next round…' : link === 'freeze' ? 'freeze survivors, then spawn round ' + nextId.toString() : 'spawn round ' + nextId.toString()}
          </span>
        </button>
        <p className="mt-2 text-xs text-text-lo">
          each step waits for a successful receipt. failed on-chain transactions still cost gas; a retry resumes from chain state.
        </p>
      </div>
    </section>
  )
}

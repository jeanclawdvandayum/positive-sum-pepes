import { useConfirmedWrite } from '../../lib/useConfirmedWrite'
// ─────────────────────────────────────────────────────────────────────────────
// DetonateButton — the zero-hour trigger (CLOCK-REDESIGN §4, §6.3).
//
// Hidden while the clock lives (now < detonationAt — the engine's `zero`
// flag is false). Appears the second remaining hits 0, CRITICAL-phase
// styling off var(--phase-critical) (the phase system owns every accent).
// One click → detonate(): permissionless on-chain, gated
// block.timestamp >= detonationAt, idempotent via mode check. Success
// flips the play page into post-round mode via onDetonated (the play page
// owns that state); the button also self-hides the moment the round lane
// reports the round no longer Active.
//
// Decorative spans (styles in public/alt/detonation.css): hazard-stripe
// crawl, fuse spark, bottom-edge fuse, and a data-state hook
// (armed|pending|done). Once armed it prefetches the set-piece's lazy 3D
// chunk (three.js). The FX itself ('detonate') is fired by useConfirmedWrite
// on write success; never fired here. prefers-reduced-motion keeps the
// pending fill static.
// ─────────────────────────────────────────────────────────────────────────────

import { useEffect, useState } from 'react'

import { loadBoom3d } from '../../alt/fx/boomLoader'

import { controllerAbi } from '../../lib/abi'
import { usePhase } from '../../phase/PhaseEngine'
import type { RoundInfo } from '../../lib/useRound'
import { PixelIcon } from '../../components/PixelIcon'

type Step = 'idle' | 'pending' | 'done'

export default function DetonateButton({
  round,
  onDetonated,
}: {
  round: RoundInfo
  onDetonated: () => void
}) {
  const { zero } = usePhase()
  const [step, setStep] = useState<Step>('idle')
  const [error, setError] = useState<string | null>(null)
  const { writeContractAsync } = useConfirmedWrite()
  const armed = zero && round.mode === 1 && !!round.controller

  // warm the detonation's 3D scene while the player looks at the armed button
  useEffect(() => {
    if (!armed) return
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return
    loadBoom3d().catch(() => {
      // the set-piece retries at mount and falls back to its CSS cloud
    })
  }, [armed])

  // the clock still lives, or the round already left Active (detonated by
  // someone else / flattened) — nothing to press
  if (!armed) return null

  async function detonate() {
    if (!round.controller || step !== 'idle') return
    setError(null)
    setStep('pending')
    try {
      await writeContractAsync({
        address: round.controller,
        abi: controllerAbi,
        functionName: 'detonate',
        gas: 1_000_000n, // settlement only; successor uses resumable birth steps
      })
      setStep('done')
      onDetonated()
    } catch (e) {
      setError(e instanceof Error ? e.message.slice(0, 140) : 'detonation failed')
      setStep('idle')
    }
  }

  const label = step === 'pending' ? 'detonating…' : step === 'done' ? 'detonated ✓' : 'detonate'

  return (
    <div className="mt-6 flex flex-col items-center gap-1.5">
      <button
        onClick={detonate}
        disabled={step !== 'idle'}
        data-pending={step === 'pending' || undefined}
        data-state={step === 'idle' ? 'armed' : step}
        aria-label="detonate — settle the round"
        className={`tx-action relative flex items-center gap-2.5 overflow-hidden rounded-xl border border-phase-critical/60 bg-phase-critical/10 px-8 py-3 font-display text-xl text-phase-critical transition hover:bg-phase-critical/20 active:translate-y-[1px] disabled:cursor-wait disabled:opacity-80 alt-detonate`}
      >
        <span className="pl-btn-fill" aria-hidden="true" />
        <span className="dtn-stripes" aria-hidden="true" />
        <span className="dtn-bomb">
          <PixelIcon name="bomb" size={26} />
          <span className="dtn-spark" aria-hidden="true" />
        </span>
        <span className="relative">{label}</span>
        <span className="dtn-fuse" aria-hidden="true" />
      </button>
      {error ? (
        <p className="max-w-md break-words text-center text-xs text-phase-critical">{error}</p>
      ) : (
        <p className="pl-context font-data text-xs">
          big red button. anyone can press it. the ladder decides who gets paid.
        </p>
      )}
    </div>
  )
}

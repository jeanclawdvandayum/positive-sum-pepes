// lifecycle.ts — the rules-v4 post-detonation timeline, derived purely from
// facts the contracts expose. One source for every shell (play, stake,
// graveyard): the UI never invents a phase the contracts do not have.
//
//   detonate() → cooldown [flatTime … flatTime + cooldownDuration)
//   → freezeSurvivors() (permissionless, idempotent)
//   → reserveSpawn → birthStep ×3 (permissionless, gated on the freeze)
//   → successor launchPooledBuy → sweepRolledMix (the roll)
//
// What stays open, and when it closes:
//   fee claims · flat-curve withdraw · pot claim   from flatTime, forever
//   claimPredepositPSP (share → pepe)              closes at the FREEZE (RolledByDefault)
//   exitParkedShare (share → mixETH, the opt-out)  closes at the SWEEP (RollWindowClosed)
//   staked PSP withdraw (the opt-out)               closes at the SWEEP (RolledAway)

export interface LifecycleFacts {
  flatTime: bigint | undefined
  cooldownDuration: bigint | undefined
  survivorsFrozen: boolean | undefined
  rollSwept: boolean | undefined
  now: bigint
}

export type RebirthStep = 'cooldown' | 'freeze' | 'spawn' | 'swept'

export function cooldownEndOf(flatTime: bigint | undefined, cooldownDuration: bigint | undefined): bigint | undefined {
  if (flatTime === undefined || flatTime <= 0n || cooldownDuration === undefined) return undefined
  return flatTime + cooldownDuration
}

/// Which link of the rebirth chain the dying round is on. undefined before
/// detonation and on rounds whose contracts predate the cooldown (the staker
/// has no freezeSurvivors, so the birth is not gated on it).
export function rebirthStep(f: LifecycleFacts): RebirthStep | undefined {
  if (f.flatTime === undefined || f.flatTime <= 0n) return undefined
  if (f.rollSwept === true) return 'swept'
  if (f.survivorsFrozen === true) return 'spawn'
  const end = cooldownEndOf(f.flatTime, f.cooldownDuration)
  if (end === undefined) return undefined
  return f.now < end ? 'cooldown' : 'freeze'
}

/// Seconds until freezeSurvivors becomes callable. undefined when there is
/// nothing to wait for (pre-detonation, legacy round, or already open).
export function cooldownRemainingSec(f: LifecycleFacts): bigint | undefined {
  if (rebirthStep(f) !== 'cooldown') return undefined
  const end = cooldownEndOf(f.flatTime, f.cooldownDuration)
  return end === undefined ? undefined : end - f.now
}

/// Unclaimed IBCO shares can still become pepes. undefined = the facts are
/// not on chain for this round (pre-v4) or the round is not dead, so the
/// caller falls back to its launch-phase claim rules.
export function shareClaimsOpen(f: Pick<LifecycleFacts, 'flatTime' | 'survivorsFrozen' | 'rollSwept'>): boolean | undefined {
  if (f.flatTime === undefined || f.flatTime <= 0n) return undefined
  if (f.survivorsFrozen === undefined || f.rollSwept === undefined) return undefined
  return !f.survivorsFrozen && !f.rollSwept
}

/// The opt-out window for idle capital: parked-share exits and staked-PSP
/// withdrawal stay open from detonation until the successor's sweep.
export function rollExitOpen(f: Pick<LifecycleFacts, 'flatTime' | 'rollSwept'>): boolean | undefined {
  if (f.flatTime === undefined || f.flatTime <= 0n) return undefined
  return f.rollSwept === undefined ? undefined : !f.rollSwept
}

/// Whether a wallet holding live staked principal at this moment is on the
/// next round's greenlist: true once the map froze, and still true while the
/// cooldown runs (withdrawing before the freeze is the only way off).
export function survivorStanding(f: Pick<LifecycleFacts, 'flatTime' | 'survivorsFrozen' | 'rollSwept'>, isSurvivor: boolean | undefined): 'frozen' | 'pending' | undefined {
  if (isSurvivor !== true || f.flatTime === undefined || f.flatTime <= 0n) return undefined
  if (f.rollSwept === true) return undefined
  if (f.survivorsFrozen === true) return 'frozen'
  return 'pending'
}

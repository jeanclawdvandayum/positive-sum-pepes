import test from 'node:test'
import assert from 'node:assert/strict'
import { cooldownEndOf, rebirthStep, cooldownRemainingSec, shareClaimsOpen, rollExitOpen, survivorStanding } from '../src/lib/lifecycle.ts'

const FLAT = 1_000_000n
const DAY = 86_400n
const facts = (over = {}) => ({ flatTime: FLAT, cooldownDuration: DAY, survivorsFrozen: false, rollSwept: false, now: FLAT + 1n, ...over })

test('cooldownEnd is flatTime + cooldownDuration and nothing before detonation', () => {
  assert.equal(cooldownEndOf(FLAT, DAY), FLAT + DAY)
  assert.equal(cooldownEndOf(0n, DAY), undefined)
  assert.equal(cooldownEndOf(undefined, DAY), undefined)
  assert.equal(cooldownEndOf(FLAT, undefined), undefined)
  // zero cooldown: freeze opens the moment the round is flat
  assert.equal(cooldownEndOf(FLAT, 0n), FLAT)
})

test('the rebirth chain is cooldown → freeze → spawn → swept, each link read off chain facts', () => {
  assert.equal(rebirthStep(facts({ now: FLAT + DAY - 1n })), 'cooldown')
  assert.equal(rebirthStep(facts({ now: FLAT + DAY })), 'freeze', 'the freeze opens exactly at cooldownEnd')
  assert.equal(rebirthStep(facts({ cooldownDuration: 0n })), 'freeze')
  assert.equal(rebirthStep(facts({ survivorsFrozen: true })), 'spawn')
  assert.equal(rebirthStep(facts({ survivorsFrozen: true, rollSwept: true })), 'swept')
  assert.equal(rebirthStep(facts({ rollSwept: true })), 'swept', 'the sweep closes the window regardless of the freeze')
})

test('pre-detonation and pre-v4 rounds have no rebirth step and no countdown', () => {
  assert.equal(rebirthStep(facts({ flatTime: 0n })), undefined)
  assert.equal(rebirthStep(facts({ flatTime: undefined })), undefined)
  assert.equal(rebirthStep(facts({ cooldownDuration: undefined })), undefined, 'a legacy staker has no freezeSurvivors')
  assert.equal(cooldownRemainingSec(facts({ cooldownDuration: undefined })), undefined)
})

test('the cooldown countdown is the remaining seconds, gone once the freeze opens', () => {
  assert.equal(cooldownRemainingSec(facts({ now: FLAT + 1n })), DAY - 1n)
  assert.equal(cooldownRemainingSec(facts({ now: FLAT + DAY - 1n })), 1n)
  assert.equal(cooldownRemainingSec(facts({ now: FLAT + DAY })), undefined)
  assert.equal(cooldownRemainingSec(facts({ survivorsFrozen: true })), undefined)
})

test('share → pepe claims close at the freeze; the opt-out stays open until the sweep', () => {
  assert.equal(shareClaimsOpen(facts({ now: FLAT + 1n })), true, 'during the cooldown an unclaimed share can still become a pepe')
  assert.equal(shareClaimsOpen(facts({ now: FLAT + DAY })), true, 'the freeze must be a transaction; until then claims are open')
  assert.equal(shareClaimsOpen(facts({ survivorsFrozen: true })), false, 'RolledByDefault after the freeze')
  assert.equal(shareClaimsOpen(facts({ rollSwept: true })), false)
  assert.equal(rollExitOpen(facts({ now: FLAT + 1n })), true, 'exitParkedShare is open from flatTime, not from the freeze')
  assert.equal(rollExitOpen(facts({ survivorsFrozen: true })), true, 'the exit window spans freeze → sweep')
  assert.equal(rollExitOpen(facts({ survivorsFrozen: true, rollSwept: true })), false, 'RollWindowClosed after the sweep')
})

test('unknown facts stay unknown so the UI never fabricates a gate', () => {
  assert.equal(shareClaimsOpen(facts({ survivorsFrozen: undefined })), undefined)
  assert.equal(shareClaimsOpen(facts({ rollSwept: undefined })), undefined)
  assert.equal(rollExitOpen(facts({ rollSwept: undefined })), undefined)
  assert.equal(shareClaimsOpen(facts({ flatTime: 0n })), undefined)
  assert.equal(rollExitOpen(facts({ flatTime: 0n })), undefined)
})

test('survivor standing is pending through the cooldown and frozen after, never after the sweep', () => {
  assert.equal(survivorStanding(facts({ now: FLAT + 1n }), true), 'pending')
  assert.equal(survivorStanding(facts({ survivorsFrozen: true }), true), 'frozen')
  assert.equal(survivorStanding(facts(), false), undefined)
  assert.equal(survivorStanding(facts(), undefined), undefined)
  assert.equal(survivorStanding(facts({ rollSwept: true }), true), undefined)
  assert.equal(survivorStanding(facts({ flatTime: 0n }), true), undefined, 'a live round has no greenlist to stand on')
})

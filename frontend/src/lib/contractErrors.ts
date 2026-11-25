import { decodeErrorResult, parseAbi, toFunctionSelector } from 'viem'

/** Hook errors can propagate through the controller, routers, or V4 wrapper. */
export const curveErrorSignatures = [
  'error PredepositCapacityExceeded()',
  'error SwapTooLarge()',
  'error SwapTooSmall()',
  'error ZeroOutput()',
  'error TradingHalted()',
  'error InvalidParams()',
  'error ExpPriceArg()',
  'error FullMulDivFailed()',
  'error MulWadFailed()',
  'error DivWadFailed()',
  // v3 (2026-09-14): a guarded purchase route sampled a live ticket price
  // above the caller's quoted maxTicketPrice — nothing moved, refresh.
  'error TicketPriceMoved()',
  // greenlist-IBCO (rules v3): phase + membership reverts off the controller
  'error WrongPhase()',
  'error NotGreenlisted()',
  'error GreenCapExceeded()',
  // predeposit rules v4: caps, the change-of-mind window, the survivor freeze,
  // the cooldown and the opt-out roll (controller, staker and factory)
  'error CapExceeded()',
  'error WalletCapExceeded()',
  'error ZeroAmount()',
  'error PredepositClosed()',
  'error PredepositOpen()',
  'error NotPredeposit()',
  'error ExceedsDeposit()',
  'error RolledByDefault()',
  'error RollWindowClosed()',
  'error ZeroShare()',
  'error ClockStillLive()',
  'error NotActive()',
  'error PrevNotFrozen()',
  'error SurvivorsNotFrozen()',
  'error CooldownLive()',
  'error NotFlat()',
  'error RolledAway()',
  'error NotRollSuccessor()',
  'error AlreadyDesignated()',
  'error NothingToClaim()',
  'error RoundDead()',
  'error VestNotComplete()',
  'error RequestActive()',
  'error NotDecaying()',
  'error NotLocker()',
  'error ReservationActive()',
  'error ReservationStale()',
  'error NoReservation()',
  'error PredictMismatch()',
  'error RoundNotDestroyed()',
  'error NotLatestRound()',
  'error RoundAlreadyDestroyed()',
  'error GameConfigUnset()',
  'error WindowTooShort()',
  'error NotDetonated()',
  'error BadSeatIndex()',
  'error BuyingDisabled()',
  'error BuyZeroAmount()',
  'error InvalidMode()',
  'error InsufficientFees()',
  'error SellExceedsSupply()',
  'error SineV3Domain()',
  'error SineV3PriceDomain()',
  'error SineV3PriceOverflow()',
  'error SineV3PrimitiveDomain()',
  'error SineV3Coefficient()',
  'error SineV3DataMismatch()',
  'error SineV3InverseDidNotConverge()',
  'error InvalidRoundHook()',
  'error WrappedError(address target, bytes4 selector, bytes reason, bytes details)',
] as const
const abi = parseAbi(curveErrorSignatures)
const arithmetic = 'This amount exceeds the contract’s arithmetic capacity. Try a smaller amount.'
const messages: Record<string, string> = {
  PredepositCapacityExceeded: 'This pool is too small at its launch price to allocate every deposit proportionally. It needs more backing before more deposits can be recorded.',
  SwapTooLarge: 'This trade exceeds the maximum input or output for one transaction. Try a smaller amount.',
  SwapTooSmall: 'This trade is below the minimum supported amount. Increase the amount.',
  ZeroOutput: 'This trade would return zero tokens. Check the amount and quote.',
  TradingHalted: 'The round’s timer has ended. Detonation opens settlement and claims.',
  InvalidParams: 'These values cannot form a valid curve. Check the amount and round configuration.',
  ExpPriceArg: 'This trade reaches beyond the curve’s supported price range. Try a smaller amount.',
  FullMulDivFailed: arithmetic,
  WrongPhase: 'This deposit window has moved on. Refresh for the current phase and try again.',
  NotGreenlisted: 'This wallet is not on this round’s greenlist. Your turn comes at the open window.',
  GreenCapExceeded: 'This deposit passes the greenlist per-wallet cap. Try a smaller amount.',
  MulWadFailed: arithmetic,
  DivWadFailed: arithmetic,
  TicketPriceMoved: 'The ticket price rose past your quoted maximum before the trade landed. Nothing was spent — refresh for a new quote.',
  SineV3Domain: 'This trade exceeds the curve’s supported reserve range. Try a smaller amount.',
  SineV3PriceDomain: 'This trade reaches a price the curve cannot represent. Try a smaller amount.',
  SineV3PriceOverflow: 'This trade reaches a price the curve cannot represent. Try a smaller amount.',
  SineV3PrimitiveDomain: 'This trade exceeds the curve’s supported reserve range. Try a smaller amount.',
  SineV3Coefficient: 'The curve’s settlement data failed an internal consistency check. The transaction reverted. Report this failure before retrying.',
  SineV3DataMismatch: 'The curve’s settlement data does not match its deployment record. The transaction reverted. Report this failure.',
  SineV3InverseDidNotConverge: 'The curve could not calculate a complete sell quote. The transaction reverted. Report this quote failure before retrying.',
  InvalidRoundHook: 'This reinvestment targets a different round. Refresh the selected position before retrying.',
  CapExceeded: 'This deposit would pass the pool cap. Lower the amount to what remains.',
  WalletCapExceeded: 'This deposit would pass the per-wallet cap for this window. Try a smaller amount.',
  ZeroAmount: 'The amount is zero. Enter a positive amount.',
  PredepositClosed: 'The pooled buy already launched. Deposits are closed for this round.',
  PredepositOpen: 'The deposit window is still open. Launch becomes permissionless once it expires or the pool fills.',
  NotPredeposit: 'This round has no pooled-buy phase.',
  ExceedsDeposit: 'That is more than this wallet deposited.',
  RolledByDefault: 'This share rides into the next round by default. Claims closed when the survivors froze; exit the parked share from the graveyard to opt out.',
  RollWindowClosed: 'The exit window for this round is closed: the roll already swept, or the round is not flat yet.',
  ZeroShare: 'Nothing to exit: this wallet has no parked share.',
  ClockStillLive: 'The clock is still running. Detonation opens once it reaches zero.',
  NotActive: 'The round is not in its active phase.',
  PrevNotFrozen: 'The previous round’s survivors are not frozen yet.',
  SurvivorsNotFrozen: 'The previous round’s survivors are not frozen yet. Anyone can freeze them once its cooldown ends; do that first.',
  CooldownLive: 'The exit cooldown after detonation is still running. Freeze the survivors once it ends.',
  NotFlat: 'The round is still live. This opens after detonation.',
  RolledAway: 'This position’s PSP already rode into the next round. Its fees stay claimable here.',
  NotRollSuccessor: 'Only the successor round can sweep.',
  AlreadyDesignated: 'This round already has a successor.',
  NothingToClaim: 'Nothing to claim right now.',
  RoundDead: 'This round is over.',
  VestNotComplete: 'The withdrawal horizon has not elapsed yet.',
  RequestActive: 'A withdrawal is already requested for this position.',
  NotDecaying: 'This position has no weight left to decay.',
  NotLocker: 'Only the locker can do this.',
  ReservationActive: 'A round reservation is already active. Resume the birth steps.',
  ReservationStale: 'The reservation went stale. Start the rebirth again.',
  NoReservation: 'No round is reserved. Reserve the spawn first.',
  PredictMismatch: 'The predicted round address changed. Start the rebirth again.',
  RoundNotDestroyed: 'This round is still live.',
  NotLatestRound: 'Only the latest round can be reborn.',
  RoundAlreadyDestroyed: 'This round is already destroyed.',
  GameConfigUnset: 'The deployment’s game config is unset.',
  WindowTooShort: 'That window is shorter than the deployment allows.',
  NotDetonated: 'The round has not detonated yet.',
  BadSeatIndex: 'That ladder seat does not exist.',
  BuyingDisabled: 'Trading is closed for this round.',
  BuyZeroAmount: 'The buy amount is zero.',
  InvalidMode: 'The round is in a phase where this action is not allowed.',
  InsufficientFees: 'Not enough fees to pay out.',
  SellExceedsSupply: 'This sell exceeds the PSP supply.',
}
const selectors = new Map(Object.keys(messages).map(name => [toFunctionSelector(`${name}()`), name]))

function decodedName(value: unknown, depth = 0): string | undefined {
  if (depth > 4) return undefined
  if (typeof value === 'string' && /^0x[\da-f]+$/i.test(value) && value.length <= 131072) {
    try { return decodedName(decodeErrorResult({ abi, data: value as `0x${string}` }), depth + 1) }
    catch { return undefined }
  }
  if (!value || typeof value !== 'object') return undefined
  const { errorName, args } = value as { errorName?: string; args?: readonly unknown[] }
  if (errorName === 'WrappedError' && Array.isArray(args)) return decodedName(args[2], depth + 1)
  return errorName && Object.hasOwn(messages, errorName) ? errorName : undefined
}

/** Translate known reverts only. Preserve wallet rejections and receipt status. */
export function userFacingContractError(error: unknown): unknown {
  let current = error
  const seen = new Set<unknown>()
  while (current instanceof Error && !seen.has(current)) {
    seen.add(current)
    const message = current.message
    if (Object.values(messages).includes(message)) return error
    let name = decodedName((current as Error & { data?: unknown }).data)
    if (!name) name = Object.keys(messages).find(key => new RegExp(`\\b${key}\\b`).test(message))
    // An older ABI may only report the four-byte selector.
    if (!name) {
      const signature = /(?:signature|data)[\s:\"']+(0x[\da-f]{8})(?![\da-f])/i.exec(message)?.[1]
      if (signature) name = selectors.get(signature.toLowerCase() as `0x${string}`)
    }
    if (name) return new Error(messages[name], { cause: error })
    current = current.cause
  }
  return error
}

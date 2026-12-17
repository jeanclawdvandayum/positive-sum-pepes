/// One staked pepe as the stake pages read it: position id, locked amount,
/// the epoch a withdrawal was requested for (0 = none), undefined while loading.
export interface PepeEntry {
  id: bigint
  amount: bigint
  requestEpoch: bigint
  withdrawing: boolean | undefined
}

import AltGraveyardView from '../alt/grave-view'
import { useAccount } from 'wagmi'
import { useGraveyard } from './play/useGraveyard'

export default function Graveyard() {
  const { rounds, checked, error } = useGraveyard()
  const { isConnected } = useAccount()

  return <AltGraveyardView rounds={rounds} checked={checked} error={error} connected={isConnected} />
}

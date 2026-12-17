import AltShell from './alt/AltShell'
import TransactionToasts from './components/TransactionToasts'
import { useEffect } from 'react'
import { WagmiProvider } from 'wagmi'
import { RainbowKitProvider } from '@rainbow-me/rainbowkit'
import { altRainbowTheme } from './alt/rainbowTheme'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { HashRouter } from 'react-router-dom'
import { wagmiConfig } from './lib/config'
import { ThemeProvider, useTheme } from './lib/theme'
import { setDeadline } from './phase/PhaseEngine'
import { useRound } from './lib/useRound'
import WalletPepeAvatar from './components/WalletPepeAvatar'
import { ReferralProvider } from './components/ReferralCard'

const queryClient = new QueryClient()

/// CLOCK-REDESIGN §6.1 — the ONE caller of PhaseEngine.setDeadline (the
/// engine fetches nothing; red-line). detonationAt rides useRound's shared
/// 4s lane (useRound adds the read); seconds → ms here. A round that left
/// Active (flat = post-detonation, destroyed, predeposit) disarms the clock
/// so it retires to its idle frame instead of freezing at 00:00:00.
function DeadlineWire() {
  const round = useRound()
  const armed = round.mode === 1 && round.detonationAt !== undefined && round.detonationAt > 0n
  useEffect(() => {
    setDeadline(armed && round.detonationAt !== undefined ? Number(round.detonationAt) * 1000 : undefined)
  }, [armed, round.detonationAt])
  return null
}

function Shell() {
  const { resolved } = useTheme()

  return (
    <WagmiProvider config={wagmiConfig}>
      <QueryClientProvider client={queryClient}>
        <RainbowKitProvider avatar={WalletPepeAvatar} theme={altRainbowTheme(resolved)} modalSize="compact">
          <HashRouter>
            <ReferralProvider>
              <DeadlineWire />
              <AltShell />
              <TransactionToasts />
            </ReferralProvider>
          </HashRouter>
        </RainbowKitProvider>
      </QueryClientProvider>
    </WagmiProvider>
  )
}

export default function App() {
  return (
    <ThemeProvider>
      <Shell />
    </ThemeProvider>
  )
}

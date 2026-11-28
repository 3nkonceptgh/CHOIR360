import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import App from './App.tsx'
import './index.css'
import { SessionProvider } from './lib/session.tsx'
import { supabaseConfigured } from './lib/supabase.ts'

const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 30_000, refetchOnWindowFocus: false, retry: 1 } },
})

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>{supabaseConfigured ? <SessionProvider><App /></SessionProvider> : <App />}</BrowserRouter>
    </QueryClientProvider>
  </StrictMode>,
)

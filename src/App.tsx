import { Route, Routes } from 'react-router-dom'
import { supabaseConfigured } from './lib/supabase'

function Home() {
  return (
    <main className="mx-auto flex min-h-screen max-w-2xl flex-col justify-center px-4 py-16">
      <p className="text-sm font-semibold uppercase tracking-widest text-accent">Choir management</p>
      <h1 className="mt-2 font-display text-5xl font-bold text-night">CHOIR360</h1>
      <div className="mt-4 h-px w-24 bg-brass" />
      <p className="mt-6 text-lg leading-relaxed">
        One place for choirs to manage members, music, events, attendance and finances.
      </p>
      <p
        className={`mt-8 inline-flex w-fit items-center gap-2 rounded-full px-4 py-1.5 text-sm font-medium ${
          supabaseConfigured ? 'bg-green-100 text-green-800' : 'bg-amber-100 text-amber-900'
        }`}
      >
        <span className={`h-2 w-2 rounded-full ${supabaseConfigured ? 'bg-green-600' : 'bg-amber-500'}`} />
        {supabaseConfigured ? 'Database connected' : 'Database not connected yet'}
      </p>
    </main>
  )
}

export default function App() {
  return (
    <Routes>
      <Route path="*" element={<Home />} />
    </Routes>
  )
}

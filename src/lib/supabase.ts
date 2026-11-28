import { createClient, type SupabaseClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined
const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined

/** True once the Supabase project URL and publishable key are set (.env.local or Netlify). */
export const supabaseConfigured = Boolean(url && anonKey)

// The publishable key is public by design: Row Level Security and the database functions
// decide what each signed-in person may read or change. Never put a secret key here.
export const supabase: SupabaseClient = supabaseConfigured
  ? createClient(url!, anonKey!, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } })
  : (null as unknown as SupabaseClient)

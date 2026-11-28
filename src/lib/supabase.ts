import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined
const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined

/** True once the Supabase project URL and anon key are set in .env.local (or Netlify). */
export const supabaseConfigured = Boolean(url && anonKey)

// The anon key is public by design: Row Level Security in the database decides
// what each signed-in person may read or change. Never put the service_role key here.
export const supabase = supabaseConfigured ? createClient(url!, anonKey!) : null

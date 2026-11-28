import { useQuery } from '@tanstack/react-query'
import { supabase } from './supabase'

export type Level = 'platform' | 'organisation' | 'choir'

/** A database error turned into the plain sentence the database wrote for people. */
export class ApiError extends Error {
  code?: string
  constructor(message: string, code?: string) {
    super(message)
    this.code = code
  }
}

function friendly(err: { message?: string; code?: string } | null): ApiError {
  const msg = err?.message ?? 'Something went wrong.'
  if (/Failed to fetch|NetworkError|fetch failed/i.test(msg)) return new ApiError('Cannot reach the server. Check your internet connection and try again.')
  if (err?.code === '42501' && /permission denied for/i.test(msg)) return new ApiError('You do not have permission to do that.', err.code)
  if (err?.code === 'PGRST202') return new ApiError('This action is not available yet. Refresh the page and try again.', err.code)
  if (err?.code === '23505') return new ApiError('That already exists.', err.code)
  return new ApiError(msg, err?.code)
}

/** Calls a database action (RPC). Throws ApiError with a readable message. */
export async function rpc<T = unknown>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args)
  if (error) throw friendly(error)
  return data as T
}

/** Unwraps a table query result. */
export async function rows<T = unknown>(q: PromiseLike<{ data: T | null; error: { message?: string; code?: string } | null }>): Promise<T> {
  const { data, error } = await q
  if (error) throw friendly(error)
  return data as T
}

export type Setting = {
  key: string; value: string; label: string; grp: string; type: string; options: string[]; help: string; is_public: boolean; required: boolean; sort: number
}

/** Platform settings visible to the caller (public ones for everybody). */
export function useSettings() {
  return useQuery({
    queryKey: ['settings'],
    queryFn: () => rows<Setting[]>(supabase.from('settings').select('*').order('sort')),
    staleTime: 5 * 60_000,
  })
}

export function useSetting(key: string, fallback = '') {
  const { data } = useSettings()
  return data?.find((s) => s.key === key)?.value || fallback
}

export function useOptions(key: string): string[] {
  const { data } = useSettings()
  return data?.find((s) => s.key === key)?.options ?? []
}

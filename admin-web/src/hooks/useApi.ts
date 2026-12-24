// 화면에서 API를 불러오는 작은 훅
import { useCallback, useEffect, useLayoutEffect, useRef, useState, type DependencyList } from 'react'
import { errorMessage } from '../api/client'

export interface ApiState<T> {
  data: T | undefined
  error: string | null
  loading: boolean
  /** 다시 불러오기 */
  reload: () => Promise<void>
  /** 저장 후 응답으로 화면 값을 바로 바꿀 때 */
  setData: React.Dispatch<React.SetStateAction<T | undefined>>
}

/**
 * const { data, error, loading, reload } = useApi(() => api.getGroup(groupId!), [groupId])
 * deps가 바뀌면 다시 부르고, 늦게 온 이전 응답은 버린다.
 */
export function useApi<T>(fn: () => Promise<T>, deps: DependencyList): ApiState<T> {
  const [data, setData] = useState<T>()
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const seq = useRef(0)
  const fnRef = useRef(fn)
  useLayoutEffect(() => { fnRef.current = fn })

  const reload = useCallback(async () => {
    const my = ++seq.current
    setLoading(true)
    setError(null)
    try {
      const v = await fnRef.current()
      if (my === seq.current) setData(v)
    } catch (e) {
      if (my === seq.current) setError(errorMessage(e))
    } finally {
      if (my === seq.current) setLoading(false)
    }
  }, [])

  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => { void reload() }, deps)

  return { data, error, loading, reload, setData }
}

/**
 * 버튼 동작용: const save = useAction(async () => {...}); <Button onClick={save.run} disabled={save.busy}>
 * 실패하면 save.error 에 문장이 들어간다 (던지지 않음). run은 성공하면 결과, 실패하면 undefined.
 */
export function useAction<A extends unknown[], R>(fn: (...args: A) => Promise<R>) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const fnRef = useRef(fn)
  useLayoutEffect(() => { fnRef.current = fn })
  const run = useCallback(async (...args: A): Promise<R | undefined> => {
    setBusy(true)
    setError(null)
    try {
      return await fnRef.current(...args)
    } catch (e) {
      setError(errorMessage(e))
      return undefined
    } finally {
      setBusy(false)
    }
  }, [])
  return { run, busy, error, setError }
}

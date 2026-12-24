// 좌표 한 칸 붙여 넣기: "위도, 경도" / 전체·짧은 Plus Code / 구글 지도 링크 (lib/coords.resolveCoordinates)
import { useState } from 'react'
import { api } from '../../api'
import { Button } from '../../components/ui'
import { FALLBACK_MESSAGE, resolveCoordinates, type CoordResult } from '../../lib/coords'
import type { LatLng } from '../../lib/geo'
import { formatCoord } from './spotForm'

const SOURCE_LABEL = { latlng: '위도·경도', pluscode: 'Plus Code', link: '구글 지도 링크' } as const

export function CoordinatePaste({ reference, onResolved }: {
  /** 짧은 Plus Code 기준점 */
  reference: LatLng | null
  onResolved: (pos: LatLng) => void
}) {
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<CoordResult | null>(null)

  async function resolve() {
    setBusy(true)
    try {
      const r = await resolveCoordinates(text, { reference, resolveLink: api.resolveLink })
      setResult(r)
      if (r.ok) onResolved({ lat: r.lat, lng: r.lng })
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="coord-paste">
      <label className="field-label" htmlFor="coord-paste-input">좌표 붙여 넣기</label>
      <div className="row">
        <input
          id="coord-paste-input"
          className="grow"
          value={text}
          placeholder="36.515313, 126.593953 / 8Q88GH8V+4HG / GH8V+4HG / 구글 지도 링크"
          onChange={(e) => { setText(e.target.value); setResult(null) }}
          onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); if (text.trim()) void resolve() } }}
        />
        <Button onClick={() => void resolve()} busy={busy} disabled={!text.trim()}>좌표로 바꾸기</Button>
      </div>
      {result?.ok && (
        <p className="field-msg" role="status">
          {SOURCE_LABEL[result.source]}{result.plusCode ? ` ${result.plusCode}` : ''} → {formatCoord(result.lat)}, {formatCoord(result.lng)} 로 옮겼습니다
        </p>
      )}
      {result && !result.ok && <p className="field-msg error" role="alert">{result.error.includes(FALLBACK_MESSAGE) ? result.error : `${result.error}. ${FALLBACK_MESSAGE}`}</p>}
      {!result && (
        <p className="field-msg">
          짧은 Plus Code는 {reference ? `코스 기준점(${formatCoord(reference.lat)}, ${formatCoord(reference.lng)}) 근처로` : '기준점이 없어 풀 수 없습니다. 전체 코드를 넣어 주세요'} 복원합니다.
        </p>
      )}
    </div>
  )
}

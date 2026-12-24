// 사진 저장: 회전 보정, 긴 변 축소, JPEG 재압축. sharp는 기본으로 EXIF(촬영 위치 포함)를 지운다.
// 크기 맞추기(M6 D2, contracts/api.md '사진 크기 맞추기'): 결과가 목표 크기(rules.json admin_warnings.upload_target_kb)를
// 넘으면 품질을 단계적으로 낮추고, 그래도 넘으면 긴 변을 줄인다. 끝까지 못 맞추면 가장 작은 결과와 sizeWarning을 돌려준다.
import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

const IMAGE_FORMATS = ['jpeg', 'png', 'webp', 'heif', 'avif', 'tiff', 'gif'];

// maxEdge, quality: config.imageMaxEdge, config.imageQuality (IMAGE_MAX_EDGE, IMAGE_QUALITY)
// maxInputPixels: config.imageMaxInputPixels (받는 사진의 가로×세로 상한)
// targetBytes: rules.json admin_warnings.upload_target_kb를 바이트로 (rules.mjs uploadTargetBytes)
// fit: config.imageFit { qualitySteps, edgeScale, minEdge, maxAttempts }
// 값이 잘못됐으면 던진다. server.mjs는 이때 서버를 시작하지 않는다
export function createMediaStore({ mediaDir, maxEdge, quality, maxInputPixels, targetBytes, fit, sharpImpl }) {
  if (!(targetBytes > 0)) throw new Error('createMediaStore: targetBytes(rules.json admin_warnings.upload_target_kb)가 필요합니다');
  checkImageSettings({ maxEdge, quality, maxInputPixels });
  checkFit(fit);
  const root = path.resolve(mediaDir);
  let sharpPromise = sharpImpl ? Promise.resolve(sharpImpl) : null;
  const getSharp = () => (sharpPromise ??= import('sharp').then((m) => m.default));

  const abs = (rel) => {
    const p = path.resolve(root, rel);
    if (!p.startsWith(root + path.sep)) throw new Error('잘못된 사진 경로');
    return p;
  };

  return {
    root,
    // options.targetBytes: 테스트에서 목표를 바꿔 넣을 때만 쓴다
    async saveImage(buffer, folder, options = {}) {
      const sharp = await getSharp();
      const target = options.targetBytes ?? targetBytes;
      // 머리글만 읽는다. 픽셀 한도는 여기서 끄고 아래에서 따로 검사해, 큰 사진과 이미지가 아닌 파일의 문구를 나눈다
      let meta;
      try { meta = await sharp(buffer, { limitInputPixels: false }).metadata(); } catch { meta = null; }
      if (!meta || !IMAGE_FORMATS.includes(meta.format)) {
        throw Object.assign(new Error('이미지 파일이 아닙니다'), { status: 400 });
      }
      if (meta.width * meta.height > maxInputPixels) {
        const limit = String(maxInputPixels).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
        throw Object.assign(new Error(`해상도가 너무 큽니다 (${meta.width}×${meta.height}). 가로×세로 ${limit}화소 이하로 줄여 올려 주세요`), { status: 400 });
      }
      // 머리글은 읽혔지만 픽셀을 풀다 실패한 파일(잘린 파일, 머리글이 실제보다 큰 파일)은 400
      let fitted;
      try {
        fitted = await fitJpeg(sharp, buffer, { maxEdge, quality, target, fit, maxInputPixels });
      } catch (e) {
        throw Object.assign(new Error('사진을 읽을 수 없습니다'), { status: 400, cause: e });
      }
      const { data, info } = fitted;
      const rel = `${folder}/${crypto.randomUUID()}.jpg`;
      const file = abs(rel);
      await fs.mkdir(path.dirname(file), { recursive: true });
      const tmp = `${file}.tmp`;
      await fs.writeFile(tmp, data);
      await fs.rename(tmp, file);
      const saved = { path: rel, width: info.width, height: info.height, bytes: data.length };
      if (data.length > target) saved.sizeWarning = { bytes: data.length, target_bytes: target };
      return saved;
    },
    async remove(paths) {
      for (const rel of paths || []) {
        if (!rel) continue;
        await fs.rm(abs(rel), { force: true });
      }
    },
  };
}

function checkImageSettings({ maxEdge, quality, maxInputPixels }) {
  const bad = (what, v) => { throw new Error(`사진 설정 ${what} (받은 값: ${v})`); };
  if (!(Number.isInteger(quality) && quality >= 1 && quality <= 100)) bad('IMAGE_QUALITY는 1~100 정수입니다', quality);
  if (!(Number.isInteger(maxEdge) && maxEdge > 0)) bad('IMAGE_MAX_EDGE는 양의 정수입니다', maxEdge);
  if (!(Number.isInteger(maxInputPixels) && maxInputPixels > 0)) bad('imageMaxInputPixels(config)는 양의 정수입니다', maxInputPixels);
}

function checkFit(fit) {
  const bad = (what) => { throw new Error(`createMediaStore: fit.${what} (config.imageFit)`); };
  if (!fit || typeof fit !== 'object') bad('설정이 없습니다');
  if (!Array.isArray(fit.qualitySteps) || !fit.qualitySteps.every((q) => Number.isInteger(q) && q >= 1 && q <= 100)) bad('qualitySteps는 1~100 정수 배열입니다');
  if (!(fit.edgeScale > 0 && fit.edgeScale < 1)) bad('edgeScale은 0과 1 사이입니다');
  if (!(Number.isInteger(fit.minEdge) && fit.minEdge > 0)) bad('minEdge는 양의 정수입니다');
  if (!(Number.isInteger(fit.maxAttempts) && fit.maxAttempts > 0)) bad('maxAttempts는 양의 정수입니다');
}

// 원본은 한 번만 푼다: 회전 보정과 긴 변 축소를 마친 8비트 sRGB 픽셀(메타데이터 없음)에서 여러 번 인코딩한다.
// 그래서 품질을 낮추거나 긴 변을 줄여 다시 만들어도 EXIF가 없고 회전 보정이 유지된다.
// 투명한 부분은 흰 바탕에 합성한다 (관리자 웹 lib/image.ts shrinkImage와 같게).
// 인코딩 횟수는 fit.maxAttempts를 넘지 않는다 (업로드 하나가 서버를 오래 잡지 않게).
export async function fitJpeg(sharp, buffer, { maxEdge, quality, target, fit, maxInputPixels }) {
  const base = await sharp(buffer, maxInputPixels ? { limitInputPixels: maxInputPixels } : {})
    .rotate()
    .resize({ width: maxEdge, height: maxEdge, fit: 'inside', withoutEnlargement: true })
    .flatten({ background: '#ffffff' })
    .toColourspace('srgb')
    .raw()
    .toBuffer({ resolveWithObject: true });
  const { width, height, channels } = base.info;
  const baseEdge = Math.max(width, height);

  let attempts = 0;
  let best = null;
  const encode = async (edge, q) => {
    attempts += 1;
    let img = sharp(base.data, { raw: { width, height, channels } });
    if (edge < baseEdge) img = img.resize({ width: edge, height: edge, fit: 'inside' });
    const out = await img.jpeg({ quality: q, mozjpeg: true }).toBuffer({ resolveWithObject: true });
    if (!best || out.data.length < best.data.length) best = out;
    return out.data.length <= target ? out : null;
  };

  // 1) 긴 변은 그대로, 품질을 설정값부터 단계적으로 낮춘다
  const qualities = [quality, ...fit.qualitySteps.filter((q) => q < quality)];
  for (const q of qualities) {
    if (attempts >= fit.maxAttempts) return best;
    const ok = await encode(baseEdge, q);
    if (ok) return ok;
  }
  // 2) 가장 낮은 품질에서 긴 변을 fit.edgeScale씩 줄인다 (fit.minEdge 아래로는 줄이지 않는다)
  const lastQuality = qualities[qualities.length - 1];
  let edge = baseEdge;
  while (attempts < fit.maxAttempts) {
    const next = Math.max(fit.minEdge, Math.round(edge * fit.edgeScale));
    if (next >= edge) break;
    edge = next;
    const ok = await encode(edge, lastQuality);
    if (ok) return ok;
  }
  return best;
}

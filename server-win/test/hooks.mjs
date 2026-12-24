// server/test 안의 파일이 ./support/testDb.mjs 를 import 하면 server-win/test/support/testDb.mjs 로 돌린다.
// 맥미니 하네스는 유닉스 소켓과 runuser를 써서 Windows에서 돌지 않는다.
const SERVER_TEST = new URL('../../server/test/', import.meta.url).href.toLowerCase();
const WIN_HARNESS = new URL('./support/testDb.mjs', import.meta.url).href;

export async function resolve(specifier, context, next) {
  if (specifier === './support/testDb.mjs' && context.parentURL?.toLowerCase().startsWith(SERVER_TEST)) {
    return { url: WIN_HARNESS, shortCircuit: true };
  }
  return next(specifier, context);
}

// node --import ./test/register.mjs : 맥미니용 server/test/*.test.mjs 를 고치지 않고
// 테스트 하네스(./support/testDb.mjs)만 Windows용으로 바꿔 끼운다.
import { register } from 'node:module';

register('./hooks.mjs', import.meta.url);

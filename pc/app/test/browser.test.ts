// The browser panel's address field: a site opens, anything else is searched for (BrowserPanel.go).
import { describe, expect, it } from 'vitest';
import { addressTarget } from '../src/main/tools/browserIPC';

describe('browser address field', () => {
  it('opens sites and searches for words, as the original did', () => {
    expect(addressTarget('naver.com')).toEqual({ url: 'https://naver.com' });
    expect(addressTarget('http://example.org/a?b=c')).toEqual({ url: 'http://example.org/a?b=c' });
    expect(addressTarget('서울 날씨')).toEqual({ search: '서울 날씨' });
    expect(addressTarget('what is 3.14')).toEqual({ search: 'what is 3.14' });
    expect(addressTarget('   ')).toBeNull();
  });
});

// kyora:// links read as on the iPad (JarvisApp.handle).
import { describe, expect, it } from 'vitest';
import { linkIn, parseLink } from '../src/main/windows/links';

describe('kyora:// links', () => {
  it('reads every action the iPad app knows', () => {
    expect(parseLink('kyora://wake')).toEqual({ kind: 'wake' });
    expect(parseLink('kyora://ask?text=make%20three%20red%20cubes')).toEqual({ kind: 'ask', text: 'make three red cubes' });
    expect(parseLink('kyora://ask?text=%ED%8C%8C%EB%9E%80%20%EA%B5%AC%20%EB%A7%8C%EB%93%A4%EC%96%B4%EC%A4%98')).toEqual({ kind: 'ask', text: '파란 구 만들어줘' });
    expect(parseLink('kyora://ask/?text=hello')).toEqual({ kind: 'ask', text: 'hello' });
    expect(parseLink('kyora://open3d')).toEqual({ kind: 'open3d' });
    expect(parseLink('kyora://sleep')).toEqual({ kind: 'sleep' });
    expect(parseLink('kyora://bridge?status=done')).toEqual({ kind: 'bridge', status: 'done' });
    expect(parseLink('kyora://bridge')).toEqual({ kind: 'bridge', status: 'success' });
  });

  it('wakes for an empty question, an unknown host or none (as the iPad does)', () => {
    expect(parseLink('kyora://ask')).toEqual({ kind: 'wake' });
    expect(parseLink('kyora://ask?text=%20%20')).toEqual({ kind: 'wake' });
    expect(parseLink('kyora://dance')).toEqual({ kind: 'wake' });
    expect(parseLink('kyora:')).toEqual({ kind: 'wake' });
    expect(parseLink('jarvis://open3d')).toEqual({ kind: 'open3d' });
  });

  it('ignores other links and finds the link among launch arguments', () => {
    expect(parseLink('https://example.com/?text=x')).toBeNull();
    expect(parseLink('not a url')).toBeNull();
    expect(linkIn(['C:\\Kyora\\Kyora.exe', '--autostart'])).toBeUndefined();
    expect(linkIn(['C:\\Kyora\\Kyora.exe', 'kyora://ask?text=hi'])).toBe('kyora://ask?text=hi');
    expect(linkIn(['Kyora.exe', 'JARVIS://wake'])).toBe('JARVIS://wake');
    const long = parseLink(`kyora://ask?text=${'a'.repeat(9000)}`);
    expect(long?.kind === 'ask' && long.text.length).toBe(4000);
  });
});

import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert';
import {
  l_lang, ltd, loadTranslations, loadLocaleData, l, ln
} from '../src/index.js';

// Own file, so a polluted Object.prototype cannot reach the other suites
// (node --test runs each file in its own process). Domain and language names
// come from callers and bundle files: they are data, never prototype members.

const NAMES = ['__proto__', 'constructor', 'prototype'];
const objectKeys = Object.keys;
const objectToString = Object.prototype.toString;

// Snapshot taken at load time, before any loadTranslations/loadLocaleData call.
const protoNames = Object.getOwnPropertyNames(Object.prototype).sort();
const objectNames = Object.getOwnPropertyNames(Object).sort();

function assertIntact() {
  assert.strictEqual(Object.getPrototypeOf({}), Object.prototype);
  assert.deepStrictEqual(Object.getOwnPropertyNames(Object.prototype).sort(), protoNames);
  assert.deepStrictEqual(Object.getOwnPropertyNames(Object).sort(), objectNames);
  assert.strictEqual(Object.keys, objectKeys);
  assert.strictEqual(Object.prototype.toString, objectToString);
  assert.strictEqual(({}).polluted, undefined);
  assert.strictEqual(({}).isAdmin, undefined);
  assert.strictEqual(String({}), '[object Object]');
  assert.deepStrictEqual(Object.keys({ a: 1 }), ['a']);
}

describe('names that are prototype members are ordinary names', () => {
  beforeEach(() => l_lang('de_DE'));

  for (const name of NAMES) {
    it(`loadTranslations: ${name} as domain`, () => {
      loadTranslations(name, 'de_DE', { Hi: 'Hallo-' + name });
      assertIntact();
      ltd(name);
      assert.strictEqual(l('Hi'), 'Hallo-' + name);
    });

    it(`loadTranslations: ${name} as language`, () => {
      loadTranslations('lang-' + name, name, { Hi: 'Hallo-' + name });
      assertIntact();
      ltd('lang-' + name);
      l_lang(name);
      assert.strictEqual(l('Hi'), 'Hallo-' + name);
      assert.strictEqual(ln('%d x', '%d xs', 2), '2 xs');
    });

    it(`loadTranslations: plural rule of ${name}`, () => {
      loadTranslations('plural-' + name, name, { '%d x': ['%d a', '%d b', '%d c'] },
        'nplurals=3; plural=(n==1 ? 0 : n==2 ? 1 : 2);');
      assertIntact();
      ltd('plural-' + name);
      l_lang(name);
      assert.strictEqual(ln('%d x', '%d xs', 2), '2 b');
    });

    it(`loadLocaleData: ${name} as domain`, () => {
      loadLocaleData(name, JSON.parse(
        `{"${name}":{"":{"lang":"de_DE"},"Hi":[null,"Hallo-${name}"]}}`));
      assertIntact();
      ltd(name);
      assert.strictEqual(l('Hi'), 'Hallo-' + name);
    });

    it(`loadLocaleData: ${name} as language`, () => {
      loadLocaleData('ld-' + name, { ['ld-' + name]: {
        '': { lang: name }, Hi: [null, 'Hallo-' + name] } });
      assertIntact();
      ltd('ld-' + name);
      l_lang(name);
      assert.strictEqual(l('Hi'), 'Hallo-' + name);
    });
  }

  it('a po2json file keyed __proto__ does not reach Object.prototype', () => {
    loadLocaleData('__proto__', JSON.parse(
      '{"__proto__":{"":{"lang":"isAdmin"},"Hi":[null,"Hallo"]}}'));
    assertIntact();
    ltd('__proto__');
    l_lang('isAdmin');
    assert.strictEqual(l('Hi'), 'Hallo');
  });

  it('loadLocaleData ignores a domain named like a prototype member that is absent', () => {
    loadLocaleData('constructor', {});
    assertIntact();
  });

  it('a msgid __proto__ is an entry, not the prototype of the bundle', () => {
    loadLocaleData('msgid-proto', JSON.parse(
      '{"msgid-proto":{"":{"lang":"de_DE"},"__proto__":[null,"Proto"],"Hi":[null,"Hallo"]}}'));
    assertIntact();
    ltd('msgid-proto');
    l_lang('de_DE');
    assert.strictEqual(l('__proto__'), 'Proto');
    assert.strictEqual(l('Hi'), 'Hallo');
  });

  it('a msgid __proto__ in loadTranslations data stays a lookup entry', () => {
    loadTranslations('msgid-proto2', 'de_DE', JSON.parse('{"__proto__":"Proto2"}'));
    assertIntact();
    ltd('msgid-proto2');
    assert.strictEqual(l('__proto__'), 'Proto2');
  });
});

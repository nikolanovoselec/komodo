// Run with RENOVATE_PATH=/path/to/node_modules/renovate node tests/renovate-regression.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const renovate = process.env.RENOVATE_PATH;
if (!renovate) throw new Error('Set RENOVATE_PATH to the installed Renovate package directory');
const { applyPackageRules } = require(path.join(renovate, 'dist/util/package-rules'));
const { api: RegexVersioning } = require(path.join(renovate, 'dist/modules/versioning/regex'));
const { extractPackageFile } = require(path.join(renovate, 'dist/modules/manager/docker-compose/extract'));
const config = JSON.parse(fs.readFileSync('renovate.json', 'utf8'));
async function dependency(file) {
  const result = extractPackageFile(fs.readFileSync(file, 'utf8'), file, {});
  return applyPackageRules({ ...result.deps[0], manager: 'docker-compose', packageFile: file, packageRules: config.packageRules }, 'test');
}
(async () => {
  for (const file of ['media_servers/plex/compose.yaml', 'storage/plex/compose.yaml']) {
    const dep = await dependency(file);
    assert.equal(dep.packageName, 'lscr.io/linuxserver/plex');
    const versioning = new RegexVersioning(dep.versioning.replace(/^regex:/, ''));
    assert.equal(versioning.isStable(dep.currentValue), true, `${file}: Plex hash must not be a prerelease`);
    assert.equal(versioning.isGreaterThan('1.42.2.10157-abcdef123-ls1', dep.currentValue), true, `${file}: Plex fourth version component must order before ls revision`);
    assert.equal(versioning.isGreaterThan('1.43.5.11079-b3b13e506-ls334', dep.currentValue), true);
  }
  console.log('Plex extraction, package rule and version ordering passed');
  const huntarr = await dependency('servarr/huntarr/compose.yaml');
  assert.equal(huntarr.depName, 'huntarr/huntarr');
  assert.equal(huntarr.skipReason, 'package-rules', 'obsolete Huntarr must be excluded from lookups');
  const elsewhere = await applyPackageRules({ ...huntarr, skipReason: undefined, enabled: true, manager: 'docker-compose', packageFile: 'servarr/other/compose.yaml', packageRules: config.packageRules }, 'test');
  assert.notEqual(elsewhere.skipReason, 'package-rules', 'other files must not be suppressed');
  const anotherImage = await applyPackageRules({ ...huntarr, depName: 'other/image', packageName: 'other/image', skipReason: undefined, enabled: true, packageRules: config.packageRules }, 'test');
  assert.notEqual(anotherImage.skipReason, 'package-rules', 'other images in the same file must not be suppressed');
  const otherLinuxserver = await applyPackageRules({ datasource: 'docker', depName: 'lscr.io/linuxserver/sonarr', packageName: 'lscr.io/linuxserver/sonarr', packageRules: config.packageRules }, 'test');
  const originalRule = config.packageRules.find(rule => rule.matchPackageNames?.some(name => name.includes('(?:gh|ls)cr')));
  assert.equal(otherLinuxserver.versioning, originalRule.versioning, 'other LinuxServer images retain the original versioning');
  console.log('Huntarr scoped exclusion passed');
})().catch(err => { console.error(err); process.exitCode = 1; });

// Stands in for the PowerShell side of AppUpdater with sample data, so the real interface can be clicked through in a browser.
window.__epm = { cfg: null, last: null,
  apps: [
    { id: 'powertoys', name: 'PowerToys', publisher: 'Microsoft Corporation', winget: 'Microsoft.PowerToys', source: { type: 'github', repo: 'microsoft/PowerToys' } },
    { id: 'vscode', name: 'Visual Studio Code', publisher: 'Microsoft Corporation', winget: 'Microsoft.VisualStudioCode', source: { type: 'redirect', url: 'https://update.code.visualstudio.com/latest/win32-x64-user/stable' } },
    { id: '7-zip', name: '7-Zip', publisher: 'Igor Pavlov', winget: '7zip.7zip', source: { type: 'page', url: 'https://www.7-zip.org/download.html', versionRegex: 'Download 7-Zip (\\d+\\.\\d+)', download: 'https://www.7-zip.org/a/7z{nodots}-x64.exe' } }],
  results: {
    powertoys: { status: 'ok', version: '0.102.3101', file: 'PowerToysSetup-0.102.3101-x64.exe', sha256: '4B4C49A31E8B0C2D9E5F', signer: 'Microsoft Corporation', winget: { status: 'match', version: '0.102.3101' } },
    vscode: { status: 'ok', version: '1.147.0', file: 'VSCodeSetup-x64-1.147.0.exe', sha256: '903BEE51E0117A4C11D2', signer: 'Microsoft Corporation', winget: { status: 'vendor-newer', version: '1.146.0' } },
    '7-zip': { status: 'blocked', version: '26.06', reason: 'The installer is not signed.' } } };
(function () {
  const listeners = [];
  let picks = 0;
  const emit = (type, payload, delay) => setTimeout(() => listeners.forEach(l => l({ data: { type, payload } })), delay || 60);
  const today = new Date();
  const H = 36e5, D = 864e5, iso = ms => new Date(today.getTime() - ms).toISOString();
  const L = (v, t, d, o) => ({ v, t: !!t, d: !!d, o: o || '' });
  let deployed = new Set(['NotepadPlusPlus', 'Firefox', 'TemurinJRE17', 'KeePassXC', 'Wireshark', 'PuTTY', 'VSCode', 'Finance3F']);
  const fleet = () => ({ workerUrl: window.__workerUrl || '', apps: [
    { id: '7Zip', name: '7-Zip', version: '24.08', type: 'intunewin', builtAt: iso(picks ? 60e3 : 4 * 60e3), outputDir: 'x', newerVersion: '25.01', wingetId: '7zip.7zip', tested: false,
      ledger: [L('23.01', 1, 1, 'ok'), L('24.07', 1, 1, 'ok'), L('24.08')] },
    { id: 'NotepadPlusPlus', name: 'Notepad++', version: '8.6.9', type: 'psadt-v4', profile: 'Contoso', builtAt: iso(2 * D), outputDir: 'x', tested: true, ledger: [L('8.6.7', 1, 1, 'ok'), L('8.6.8', 1, 1, 'ok'), L('8.6.9', 1, 1)] },
    { id: 'VSCode', name: 'Visual Studio Code', version: '1.95.3', type: 'runtime', builtAt: iso(9 * D), outputDir: 'x', tested: true, outcome: 'ok', newerVersion: '1.96.0', wingetId: 'Microsoft.VisualStudioCode', ledger: [L('1.94.2', 1, 1, 'ok'), L('1.95.3', 1, 1, 'ok')] },
    { id: 'Slack', name: 'Slack', version: '4.41.105', type: 'intunewin', builtAt: iso(3 * H), outputDir: 'x', tested: true, ledger: [L('4.40.128', 1, 1, 'ok'), L('4.41.105', 1)] },
    { id: 'Firefox', name: 'Mozilla Firefox', version: '132.0', type: 'runtime', builtAt: iso(12 * D), outputDir: 'x', tested: true, outcome: 'ok', ledger: [L('131.0', 1, 1, 'ok'), L('132.0', 1, 1, 'ok')] },
    { id: 'TemurinJRE17', name: 'Eclipse Temurin JRE 17', version: '17.0.13', type: 'psadt-v4', profile: 'Contoso', builtAt: iso(4 * D), outputDir: 'x', tested: true, outcome: 'failed', ledger: [L('17.0.12', 1, 1, 'ok'), L('17.0.13', 1, 1, 'failed')] },
    { id: 'KeePassXC', name: 'KeePassXC', version: '2.7.9', type: 'intunewin', builtAt: iso(20 * D), outputDir: 'x', tested: true, outcome: 'ok', newerVersion: '2.7.10', wingetId: 'KeePassXCTeam.KeePassXC', ledger: [L('2.7.8', 1, 1, 'ok'), L('2.7.9', 1, 1, 'ok')] },
    { id: 'Wireshark', name: 'Wireshark', version: '4.4.1', type: 'intunewin', builtAt: iso(15 * D), outputDir: 'x', tested: true, outcome: 'ok', ledger: [L('4.4.0', 1, 1, 'ok'), L('4.4.1', 1, 1, 'ok')] },
    { id: 'PuTTY', name: 'PuTTY', version: '0.81', type: 'intunewin', builtAt: iso(30 * D), outputDir: 'x', tested: true, outcome: 'ok', ledger: [L('0.80', 1, 1, 'ok'), L('0.81', 1, 1, 'ok')] },
    { id: 'Finance3F', name: 'Finance 3F printer', version: '61.270', type: 'printer', builtAt: iso(40 * D), outputDir: 'x', tested: true, outcome: 'ok', ledger: [L('61.270', 1, 1, 'ok')] }
  ].map(a => Object.assign(a, { status: deployed.has(a.id) ? 'deployed' : 'built - not deployed' })),
    feedbackDue: [{ id: 'NotepadPlusPlus', name: 'Notepad++', version: '8.6.9' }] });
  const handlers = {
    'get-config': () => emit('config-data', { orgName: 'Contoso IT' }),
    'get-settings': () => emit('settings-data', { orgName: 'Contoso IT', releaseCheckEnabled: true, nvdEnabled: false, showCloudflareAdvert: true,
      showGettingStarted: true, showCloudflareNav: true, onboardingSeen: true, modeExplainerSeen: true, intuneSuggested: false, intuneWrite: !!window.__intuneWrite, version: '52.5.1', releaseInfo: 'Up to date' }),
    'save-settings': p => emit('settings-saved', { ok: true }),
    'epm-state': () => emit('epm-state', { ok: true, state: window.__epm }),
    'epm-save-apps': p => { window.__epm.apps = p.apps; emit('epm-state', { ok: true, saved: true, state: window.__epm }); },
    'epm-open-device': () => {},
    'epm-signin': () => { setTimeout(() => emit('epm-code', { ok: true, code: 'B7F2-91KD' }), 400);
      setTimeout(() => emit('epm-approved', { ok: true }), 2500);
      setTimeout(() => { window.__epm.cfg = { repo: 'you/appupdater-checks', repoId: 1 }; emit('epm-setup', { ok: true, state: window.__epm }); }, 5000); },
    'get-fleet': () => emit('fleet-data', fleet()),
    'intune-signin': () => { emit('intune-code', { ok: true, code: 'HQ7K-2PXA' }, 200); emit('intune-signed-in', { ok: true, account: 'admin@contoso.onmicrosoft.com', canWrite: !!window.__intuneWrite }, 600); },
    'intune-open-device': () => {},
    'open-azure-pricing': () => { window.__pricingOpened = true; },
    'azure-signin': () => { emit('azure-code', { ok: true, code: 'AZ12-3456' }, 150); emit('azure-signed-in', { ok: true, account: 'owner@contoso.com', subscriptions: [{ id: '11111111-2222-3333-4444-555555555555', name: 'Contoso Prod' }, { id: '66666666-2222-3333-4444-555555555555', name: 'Contoso Dev' }] }, 450); },
    'azure-create': p => { window.__azCreate = p; ['Registering the Automation and Storage services', 'Resource group appupdater-epm', 'Storage for the watch list and results', 'Automation account with its own identity', 'The check runbook, every 6 hours'].forEach((t, i) => emit('azure-log', { tone: 'step', text: t }, 80 + i * 60));
      emit('azure-created', { ok: true, storageAccount: 'auepmabc1234567' }, 500); },
    'azure-grant': () => { emit('azure-grant-code', { ok: true, code: 'GR45-6789' }, 150); emit('azure-log', { tone: 'ok', text: 'The identity may change Intune device configuration' }, 350); emit('azure-granted', { ok: true }, 450); },
    'azure-test': () => { const at = new Date().toISOString();
      window.__epm = Object.assign(window.__epm, { cfg: { runner: 'azure', repo: 'Azure (appupdater-epm)' }, last: { at },
        runs: [{ at, runner: 'azure', items: [{ id: '7-zip', name: '7-Zip', status: 'ok', note: '26.07 verified, signed by Igor Pavlov; Added to Dev Tools EPM and read back' }, { id: 'powertoys', name: 'PowerToys', status: 'unchanged', note: 'No new version (0.102.3101); download skipped' }, { id: 'npp', name: 'Notepad++', status: 'blocked', note: "Signed by 'Unknown Ltd', not the approved publisher 'Notepad++'." }] }] });
      emit('azure-log', { tone: 'step', text: 'Running the check once now' }, 100); emit('azure-tested', { ok: true, state: window.__epm }, 500); },
    'azure-remove': () => { window.__epm.cfg = null; window.__epm.runs = []; emit('azure-removed', { ok: true }, 200); },
    'set-intune-write': p => { window.__intuneWrite = !!p.on; emit('intune-data', { ok: false, signedOut: true }); },
    'intune-groups': p => emit('intune-groups', { ok: true, groups: /^it/i.test(p.q) ? [{ id: '33333333-3333-3333-3333-333333333333', name: 'IT-Devs', description: 'Developers' }, { id: '44444444-4444-4444-4444-444444444444', name: 'IT-Support' }] : [] }, 200),
    'intune-apply': p => { window.__apply = p; emit('intune-apply-log', { tone: 'step', text: 'Adding to the policy' }, 100); emit('intune-apply-log', { tone: 'ok', text: 'Read back and checked' }, 200);
      emit('intune-apply-done', { ok: true, name: p.appName + ' ' + p.version }, 300); },
    'intune-signout': () => emit('intune-data', { ok: false, signedOut: true }),
    'intune-read': () => emit('intune-data', { ok: true, account: 'admin@contoso.onmicrosoft.com', canWrite: !!window.__intuneWrite, settingsPolicies: 0, policies: [
      { id: 'p1', name: 'Dev Tools EPM', assignments: [{ name: 'IT-Devs', exclude: false }], rules: [
        { name: 'PowerToys 0.101', fileName: 'PowerToysSetup-0.101.exe', hash: 'AAAA1111', ruleType: 'self', certificate: false, other: {} }] },
      { id: 'p2', name: 'EPM \u00b7 Visual Studio Code', assignments: [{ name: 'All users', exclude: false }], rules: [
        { name: 'VS Code 1.147.0', fileName: 'VSCodeSetup-x64-1.147.0.exe', hash: '903BEE51E0117A4C11D2', ruleType: 'automatic', certificate: false, other: {} },
        { name: 'Notepad++ 8.6.9', fileName: 'npp.8.6.9.Installer.x64.exe', hash: 'BBBB2222', ruleType: 'self', certificate: false, other: {} }] }] }, 300),
    'get-worker': () => emit('worker-data', { url: window.__workerUrl || '', workerName: 'app-updater', pendingDomain: '' }),
    'cf-open-tokens': () => {},
    'cf-lookup': p => emit('cf-lookup-result', p.token !== 'bad' ? { ok: true, accounts: [{ id: 'a'.repeat(32), name: 'Contoso' }, { id: 'b'.repeat(32), name: 'Contoso Labs' }] } : { ok: false, message: "Cloudflare reports this token as 'disabled'." }, 300),
    'cf-connect': p => { window.__cfConnect = p; ['KV namespace...', 'Deploying Worker...', 'Resolving Worker URL...'].forEach((t, i) => emit('cf-connect-log', { tone: 'step', text: t }, 100 + i * 150));
      setTimeout(() => { window.__workerUrl = 'https://app-updater.contoso.workers.dev'; emit('fleet-data', Object.assign(fleet(), { workerUrl: window.__workerUrl })); emit('cf-connect-done', { ok: true, url: window.__workerUrl }); }, 700); },
    'worker-action': p => { window.__workerAction = p;
      if (['redeploy', 'domain', 'password', 'rotate', 'delete'].includes(p.action)) { emit('worker-action-log', { tone: 'step', text: 'Validating token...' }, 100); emit('worker-action-log', { tone: 'ok', text: 'Token valid' }, 200); }
      if (p.action === 'offline' || p.action === 'delete') { window.__workerUrl = ''; emit('fleet-data', fleet(), 250); }
      emit('worker-action-done', { ok: true, action: p.action, domain: (p.domain || '').replace(/^https?:\/\//, '').replace(/\/$/, ''), url: p.url }, 400); },
    'remove-from-fleet': p => { window.__removed = p; emit('remove-from-fleet-result', { ok: true, everything: p.mode === 'everything' }); },
    'export-recovery-bundle': p => { window.__export = p; emit('recovery-export-result', { ok: true, path: 'C:\\Users\\admin\\AppUpdater-recovery.aurb' }); },
    'get-history': () => emit('history-data', { events: [
      ['built', '7-Zip', '7Zip', 'intunewin', '', 4 * 60e3], ['built', 'Slack', 'Slack', 'intunewin', '', 3 * H], ['deployed', 'Notepad++', 'NotepadPlusPlus', 'psadt-v4', 'Contoso', 26 * H],
      ['built', 'Notepad++', 'NotepadPlusPlus', 'psadt-v4', 'Contoso', 2 * D], ['deployed', 'Eclipse Temurin JRE 17', 'TemurinJRE17', 'psadt-v4', 'Contoso', 3 * D],
      ['built', 'Eclipse Temurin JRE 17', 'TemurinJRE17', 'psadt-v4', 'Contoso', 4 * D], ['removed', 'Zoom Workplace', 'Zoom', 'intunewin', '', 5 * D],
      ['deployed', 'Visual Studio Code', 'VSCode', 'runtime', '', 8 * D], ['built', 'Visual Studio Code', 'VSCode', 'runtime', '', 9 * D], ['deployed', 'Mozilla Firefox', 'Firefox', 'runtime', '', 11 * D]
    ].map(e => ({ event: e[0], name: e[1], id: e[2], target: e[3], profile: e[4], at: today.getTime() - e[5] })) }),
    'get-profiles': () => emit('profiles-data', { profiles: [{ Name: 'Contoso', OrgName: 'Contoso IT', LogoImagePath: '', BannerImagePath: '' }, { Name: 'Fabrikam', OrgName: 'Fabrikam Ltd', DefaultTarget: 'psadt' }, { Name: 'Northwind', OrgName: '' }], lastUsed: 'Contoso' }),
    'get-licence': () => emit('licence-data', { state: 'none', customer: '', seats: 0, expires: '', id: '', freeApps: 3, usedApps: 2, appIds: ['a', 'b'], salesEmail: 'sales@example.com' }),
    'get-driver-library': () => emit('driver-library-data', { drivers: [] }),
    'browse-installer': () => {
      picks++;
      const known = picks > 1 ? { appId: '7Zip', matchedBy: 'wingetId', lastVersion: '24.08', lastBuiltAt: today.toISOString(), lastDetectVersion: '24.08', lastInstallerVersion: '24.08',
        settings: { AppID: '7Zip', DisplayName: '7-Zip', RegistryName: '7-Zip', SilentArgs: '/S', Mode: 'simple', SimplePkgTarget: 'intunewin' } } : null;
      emit('browse-installer-result', { ok: true, path: 'C:\\Users\\admin\\Downloads\\7z2408-x64.exe', detected: {
        summary: '24.08 - Igor Pavlov', appId: '7Zip', displayName: '7-Zip', registryName: '7-Zip 24.08 (x64)', version: '24.08', silentArgs: '/S',
        installerType: '7ZipSFX', processesToKill: '7zFM', publisher: 'Igor Pavlov', known,
        chips: [{ label: '7-Zip SFX', tone: 'g', detail: 'Installer family detected from the file. The silent switch under Advanced is filled in for it: /S' },
                { label: 'Check switch', tone: 'w', detail: 'This is a self-extracting archive: the silent switch goes to the installer inside it. Confirm it with a local test before deploying.' }] } });
      emit('installer-winget-result', { path: 'C:\\Users\\admin\\Downloads\\7z2408-x64.exe', folder: { files: 1, bytes: 1613649, isRoot: false, tooMany: false }, known,
        match: { Id: '7zip.7zip', Version: '24.08', Match: 'hash', VersionMatch: true, Scope: 'machine', SilentArgs: '/S', ArpName: '7-Zip 24.08 (x64)', Latest: '25.01', Files: [] } }, 700);
    },
    'build-package': p => {
      const steps = ['Generate install script', 'Generate uninstall script', 'Generate detection script', 'Package .intunewin', 'Verify package'];
      const hold = window.__hold;
      const lines = ['Pre-deploy checks: 2 to review, nothing blocks this build', 'Writing install.ps1 (silent switch /S, close 7zFM first)', 'Writing uninstall.ps1 from the registered uninstaller',
        'Writing detect.ps1: 7-Zip 24.08 (x64), version 24.08 or later', 'Running IntuneWinAppUtil.exe -c src -s install.ps1 -o out', 'Packaged 7Zip.intunewin (1.6 MB)', 'Verifying: package opens and lists install.ps1'];
      lines.forEach((line, i) => emit('build-log', { line }, 200 + i * 260));
      steps.forEach((label, i) => { if (!hold || i < 3) emit('build-progress', { step: `${i + 1}/5`, label }, 300 + i * 350); });
      if (hold) return;
      const epm = p.SimplePkgTarget === 'epm';
      emit('build-done', { path: epm ? 'C:\\ProgramData\\AppUpdater\\_output\\7Zip-EPM-24.08' : 'C:\\ProgramData\\AppUpdater\\_output\\7Zip-Simple-24.08',
        files: epm ? ['EPM-rules.csv'] : ['7Zip.intunewin', 'install.ps1', 'uninstall.ps1', 'detect.ps1', 'EPM-rules.csv'],
        epm: epm ? [{ FileName: '7z2408-x64.exe', SHA256: '9B697F65ECC2C7B7E7E5C42D8A0C6E3F1A2B3C4D5E6F708192A3B4C5D6E7F809', Signer: '', CertificateFile: '', SuggestedRule: 'File hash' }] : [], findings: [
        { level: 'amber', code: 'known-exploited', message: 'CISA lists 1 actively exploited vulnerability in 7-Zip, most recently CVE-2025-0411 (added 2025-02-06). Check that version 24.08 includes the fixes.' },
        { level: 'amber', code: 'newer-available', message: "winget has a newer version of 7zip.7zip: 25.01." }] }, 2200);
    },
    'test-locally': p => {
      ['Found 7Zip-Simple.intunewin - decrypting and extracting for a real test...', '> Pre-check (detect.ps1)', '  --> Not detected (expected before install)', '> Install', '  exit code 0 (ran as SYSTEM)',
       "  Add/Remove Programs: '7-Zip 24.08 (x64)' version '24.08' - installed for all users", '> Post-install check (detect.ps1)', '    [SYSTEM] Detected 24.08', '  --> PASS - detected after install',
       '> Uninstall', '  exit code 0 (ran as SYSTEM)', '  --> PASS - no longer detected', '=== Local test complete ==='].forEach((line, i) => emit('test-log', { line }, 200 + i * 180));
      emit('test-log', { line: '', done: true, ok: true, suggestedDetectVersion: '24.08', wingetOffer: true }, 200 + 14 * 180);
    },
    'winget-prepare': p => emit('winget-prepared', { ok: true, id: p.id, kind: 'arp-data', summary: 'winget lists this file for 7zip.7zip 24.08 but not how it appears in Add/Remove Programs',
      preview: "Adds to the installer in manifests/7/7zip/7zip/24.08/7zip.7zip.installer.yaml:\n  AppsAndFeaturesEntries:\n  - DisplayName: '7-Zip 24.08 (x64)'\n    Publisher: 'Igor Pavlov'\n    DisplayVersion: '24.08'\n    ProductCode: '7-Zip'" }, 900),
    'winget-submit': () => emit('winget-submitted', { ok: false, message: 'This preview does not submit anything.' }, 400),
    'mark-deployed': p => { deployed.add(p.id); emit('fleet-data', fleet()); },
    'browse-script': p => emit('browse-script-result', { ok: true, field: p.field, path: 'C:\\Scripts\\configure.ps1' }),
    'preflight-preview': p => emit('preflight-preview-result', { ok: true, path: p.InstallerPath, findings: [
      { level: 'amber', code: 'known-exploited', message: 'CISA lists 1 actively exploited vulnerability in 7-Zip, most recently CVE-2025-0411. Check that 24.08 includes the fix.' },
      { level: 'amber', code: 'newer-available', message: 'winget has a newer version of 7zip.7zip: 25.01.' },
      { level: 'amber', code: 'unsigned', message: 'The installer is not signed, so where it came from cannot be confirmed.' }] }, 900),
    'get-status': () => emit('status-data', { lookups: true, nvd: true, wingetAge: 2.2, kevAge: 5, connected: !!window.__workerUrl, version: '52.5.1' })
  };
  window.chrome = window.chrome || {};
  window.chrome.webview = {
    __emit: (type, payload) => emit(type, payload, 10),
    addEventListener: (type, fn) => { if (type === 'message') listeners.push(fn); },
    postMessage: msg => { const h = handlers[msg && msg.action]; if (h) h(msg.payload || {}); }
  };
})();
// A link ending in #epm, #worker, #build or #fleet opens that screen.
window.addEventListener('load', () => setTimeout(() => {
  const go = (location.hash || '').slice(1);
  const b = go && document.querySelector(`.nav-btn[data-go="${go}"]`);
  if (b) b.click();
}, 1600));

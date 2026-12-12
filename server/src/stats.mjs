// Tableau de bord de Ramage : téléchargements, Mac installés, usage quotidien.
// Les chiffres viennent de la base du serveur de licences ; aucune donnée ne sort d'ici.

const DAYS = 30;
// Les Mac de test : l'autotest de la CI enregistre un nouveau « Mac » à chaque compilation.
const TEST_DEVICES = `(SELECT id FROM devices WHERE app_version IN ('selftest', 'test', 'dev') OR id GLOB 'aaaaaaaa*')`;
const isTestDevice = (d) => ['selftest', 'test', 'dev'].includes(d.app_version) || d.id.startsWith('aaaaaaaa');
const dayOf = (ms) => new Date(ms).toISOString().slice(0, 10);

export function collectStats(db, { isLicenseActive, github = null, now = Date.now() }) {
  const today = dayOf(now);
  const since = dayOf(now - (DAYS - 1) * 86_400_000);
  const week = dayOf(now - 6 * 86_400_000);
  const all = (sql, ...p) => db.prepare(sql).all(...p);
  const one = (sql, ...p) => db.prepare(sql).get(...p);

  // ---- Série quotidienne sur 30 jours ----
  const days = [];
  for (let i = DAYS - 1; i >= 0; i--) days.push(dayOf(now - i * 86_400_000));
  const byDay = Object.fromEntries(days.map((d) => [d, {
    day: d, downloads: 0, downloaders: 0, mobile: 0, newMacs: 0, openMacs: 0, activeMacs: 0, dictations: 0, minutes: 0, words: 0,
  }]));
  for (const r of all(`SELECT day,
      SUM(platform = 'mac') AS downloads,
      COUNT(DISTINCT CASE WHEN platform = 'mac' THEN visitor END) AS downloaders,
      SUM(platform = 'mobile') AS mobile
    FROM downloads WHERE day >= ? AND bot = 0 GROUP BY day`, since)) {
    if (byDay[r.day]) Object.assign(byDay[r.day], { downloads: r.downloads, downloaders: r.downloaders, mobile: r.mobile });
  }
  for (const r of all(`SELECT substr(first_seen, 1, 10) AS day, COUNT(*) AS n FROM devices
    WHERE substr(first_seen, 1, 10) >= ? AND id NOT IN ${TEST_DEVICES} GROUP BY day`, since)) {
    if (byDay[r.day]) byDay[r.day].newMacs = r.n;
  }
  for (const r of all(`SELECT day, COUNT(*) AS open, SUM(seconds > 0) AS active,
      SUM(dictations) AS dictations, SUM(seconds) AS seconds, SUM(words) AS words
    FROM usage_days WHERE day >= ? AND device_id NOT IN ${TEST_DEVICES} GROUP BY day`, since)) {
    if (byDay[r.day]) Object.assign(byDay[r.day], {
      openMacs: r.open, activeMacs: r.active, dictations: r.dictations, minutes: r.seconds / 60, words: r.words,
    });
  }
  const series = days.map((d) => byDay[d]);

  // ---- Chiffres clés ----
  const allDevices = all('SELECT * FROM devices');
  const devices = allDevices.filter((d) => !isTestDevice(d));
  const testDevices = allDevices.length - devices.length;
  const licenses = Object.fromEntries(all('SELECT * FROM licenses').map((l) => [l.id, l]));
  const subscribers = Object.values(licenses).filter(isLicenseActive).length;
  const activeIn = (from) => one(`SELECT COUNT(DISTINCT device_id) AS n FROM usage_days WHERE day >= ? AND seconds > 0
    AND device_id NOT IN ${TEST_DEVICES}`, from).n;
  const usageTotals = one(`SELECT COUNT(DISTINCT device_id) AS macs, SUM(dictations) AS dictations, SUM(seconds) AS seconds,
    SUM(words) AS words FROM usage_days WHERE device_id NOT IN ${TEST_DEVICES}`);
  const week7 = one(`SELECT SUM(seconds) AS seconds, SUM(dictations) AS dictations FROM usage_days WHERE day >= ?
    AND device_id NOT IN ${TEST_DEVICES}`, week);
  // Une personne = une empreinte de visiteur par jour. Les robots déguisés (bot = 1) sont comptés à part.
  const downloads = one(`SELECT COUNT(*) AS clicks, COUNT(DISTINCT day || visitor) AS people, MIN(day) AS first
    FROM downloads WHERE platform = 'mac' AND bot = 0`);
  const downloadsWeek = one(`SELECT COUNT(DISTINCT day || visitor) AS n FROM downloads
    WHERE platform = 'mac' AND bot = 0 AND day >= ?`, week).n;
  const mobileTotal = one(`SELECT COUNT(*) AS n FROM downloads WHERE platform = 'mobile' AND bot = 0`).n;
  const robotClicks = one(`SELECT COUNT(*) AS n FROM downloads WHERE bot = 1`).n;

  // ---- Installation depuis le DMG (30 jours) : fenêtre ouverte, copie réussie ou échouée, puis premier lancement ----
  const installSteps = Object.fromEntries(all(`SELECT step, COUNT(*) AS n FROM installs
    WHERE substr(at, 1, 10) >= ? GROUP BY step`, since).map((r) => [r.step, r.n]));
  const installsSince = one(`SELECT MIN(at) AS first FROM installs`).first;
  const newWeek = devices.filter((d) => d.first_seen.slice(0, 10) >= week).length;

  // ---- Rétention : parmi les Mac installés depuis au moins N jours, combien dictent encore à J+N ou après ----
  const firstDay = Object.fromEntries(devices.map((d) => [d.id, d.first_seen.slice(0, 10)]));
  const dictatedDays = {};
  for (const r of all('SELECT device_id, day FROM usage_days WHERE seconds > 0')) {
    (dictatedDays[r.device_id] ??= []).push(r.day);
  }
  const retention = [1, 7, 30].map((n) => {
    const cohort = devices.filter((d) => Date.parse(firstDay[d.id]) <= Date.parse(today) - n * 86_400_000);
    const kept = cohort.filter((d) => (dictatedDays[d.id] ?? []).some(
      (day) => Date.parse(day) >= Date.parse(firstDay[d.id]) + n * 86_400_000)).length;
    return { day: n, cohort: cohort.length, kept };
  });
  const everDictated = Object.keys(dictatedDays).filter((id) => firstDay[id]).length;

  // ---- Provenance des téléchargements (30 jours) ----
  const breakdown = (col) => all(`SELECT COALESCE(${col}, '—') AS key, COUNT(*) AS n FROM downloads
    WHERE platform = 'mac' AND bot = 0 AND day >= ? GROUP BY key ORDER BY n DESC LIMIT 8`, since);

  // ---- Mac un par un ----
  const perMac = Object.fromEntries(all(`SELECT device_id, COUNT(*) AS days, SUM(seconds > 0) AS active_days,
      SUM(dictations) AS dictations, SUM(seconds) AS seconds, SUM(words) AS words,
      MAX(CASE WHEN seconds > 0 THEN day END) AS last_dictation
    FROM usage_days GROUP BY device_id`).map((r) => [r.device_id, r]));
  const macs = devices
    .map((d) => {
      const u = perMac[d.id] ?? {};
      const license = d.license_id ? licenses[d.license_id] : null;
      const trialEnd = Date.parse(d.first_seen) + 14 * 86_400_000;
      const plan = isLicenseActive(license) ? 'abonné' : trialEnd > now ? 'essai' : 'essai fini';
      return {
        id: d.id.slice(0, 8), firstSeen: d.first_seen, lastSeen: d.last_seen, version: d.app_version, plan,
        reports: Boolean(perMac[d.id]), activeDays: u.active_days ?? 0, dictations: u.dictations ?? 0,
        minutes: (u.seconds ?? 0) / 60, words: u.words ?? 0, lastDictation: u.last_dictation ?? null,
      };
    })
    .sort((a, b) => (b.lastDictation ?? '').localeCompare(a.lastDictation ?? '') || b.lastSeen.localeCompare(a.lastSeen));

  return {
    generatedAt: new Date(now).toISOString(),
    today,
    totals: {
      githubDmg: github?.dmg ?? null,
      downloadClicks: downloads.clicks,
      downloaders: downloads.people,
      robotClicks,
      downloadsSince: downloads.first,
      downloadsWeek,
      mobileTaps: mobileTotal,
      macs: devices.length,
      testDevices,
      newMacsWeek: newWeek,
      reportingMacs: usageTotals.macs ?? 0,
      everDictated,
      activeToday: activeIn(today),
      activeWeek: activeIn(week),
      activeMonth: activeIn(since),
      subscribers,
      trials: macs.filter((m) => m.plan === 'essai').length,
      minutesWeek: (week7.seconds ?? 0) / 60,
      dictationsWeek: week7.dictations ?? 0,
      minutesTotal: (usageTotals.seconds ?? 0) / 60,
      dictationsTotal: usageTotals.dictations ?? 0,
      wordsTotal: usageTotals.words ?? 0,
    },
    series,
    retention,
    install: {
      since: installsSince,
      opened: installSteps.opened ?? 0,
      installed: installSteps.installed ?? 0,
      failed: installSteps.failed ?? 0,
      firstLaunch: series.reduce((sum, d) => sum + d.newMacs, 0),
    },
    sources: { button: breakdown('source'), referrer: breakdown('referrer'), country: breakdown('country'), lang: breakdown('lang') },
    macs,
  };
}

export { renderStats } from './stats-page.mjs';

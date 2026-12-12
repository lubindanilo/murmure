// Page HTML du tableau de bord, rendue côté serveur, sans script ni dépendance.
// Même monde visuel que la landing (DM Sans, Geist Mono, encre marine, bleu iris), servie depuis ramage-ai.com.

const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const nf = new Intl.NumberFormat('fr-FR');
const n = (v) => nf.format(Math.round(v ?? 0));
const months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const shortDay = (d) => (d ? `${Number(d.slice(8, 10))} ${months[Number(d.slice(5, 7)) - 1]}` : '');
const weekday = (d) => ['dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.'][new Date(d + 'T12:00:00Z').getUTCDay()];
const duration = (min) => {
  const m = Math.round(min ?? 0);
  if (min > 0 && m < 1) return '< 1 min';
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')}`;
};
const pct = (a, b) => (b ? `${Math.round((a / b) * 100)} %` : '');

// Une série de 30 barres. La valeur la plus haute est écrite, les autres apparaissent au survol.
function bars(series, key, label, format = n, totalOverride = null) {
  const values = series.map((d) => d[key] ?? 0);
  const max = Math.max(...values);
  const total = totalOverride ?? values.reduce((a, b) => a + b, 0);
  const w = 100 / values.length;
  const rects = values.map((v, i) => {
    const h = max ? Math.max((v / max) * 100, v ? 3 : 0) : 0;
    return `<rect x="${(i * w + w * 0.14).toFixed(2)}" y="${(100 - h).toFixed(2)}" width="${(w * 0.72).toFixed(2)}" height="${h.toFixed(2)}" rx="0.6"><title>${esc(shortDay(series[i].day))} : ${esc(format(v))}</title></rect>`;
  }).join('');
  return `<figure class="series">
    <figcaption><span>${esc(label)}</span><strong>${esc(format(total))}</strong><small>sur 30 jours</small></figcaption>
    <div class="plot">
      <svg viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label="${esc(label)} par jour, maximum ${esc(format(max))}">${rects}</svg>
      <span class="max">${max ? `max ${esc(format(max))}` : 'rien encore'}</span>
    </div>
    <div class="axis"><span>${esc(shortDay(series[0].day))}</span><span>aujourd'hui</span></div>
  </figure>`;
}

function list(rows, empty, none = 'inconnu') {
  if (!rows.length) return `<p class="empty">${esc(empty)}</p>`;
  rows = rows.map((r) => (r.key === '—' ? { ...r, key: none } : r));
  const max = Math.max(...rows.map((r) => r.n));
  return `<ul class="breakdown">${rows.map((r) => `<li><span>${esc(r.key)}</span><i style="--w:${((r.n / max) * 100).toFixed(1)}%"></i><b>${n(r.n)}</b></li>`).join('')}</ul>`;
}

export function renderStats(s) {
  const t = s.totals;
  const updated = new Date(s.generatedAt).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' });
  // On ne montre que les jours depuis la première donnée, pas une colonne de lignes vides.
  const firstData = s.series.findIndex((d) => d.downloads || d.mobile || d.newMacs || d.openMacs);
  const days = s.series.slice(firstData < 0 ? s.series.length - 1 : firstData).reverse();
  const anyUsage = t.reportingMacs > 0;

  const keyFigures = [
    ['Personnes qui téléchargent', t.downloaders,
      `${n(t.downloadsWeek)} sur 7 jours${t.downloadsSince ? `, depuis le ${shortDay(t.downloadsSince)}` : ''}`],
    ['Mac installés', t.macs, `${n(t.newMacsWeek)} nouveaux sur 7 jours`],
    ['Mac qui dictent', t.activeWeek, `sur 7 jours, ${n(t.activeToday)} aujourd'hui, ${n(t.activeMonth)} sur 30 jours`],
    ['Temps dicté', null, `${duration(t.minutesWeek)} sur 7 jours, ${n(t.dictationsWeek)} dictées`],
    ['Abonnés', t.subscribers, `${n(t.trials)} Mac en essai`],
  ];

  const dayRows = days.map((d) => `<tr${d.day === s.today ? ' class="today"' : ''}>
      <th scope="row"><span>${esc(weekday(d.day))}</span> ${esc(shortDay(d.day))}</th>
      <td>${d.downloads ? n(d.downloads) : ''}</td>
      <td>${d.downloaders ? n(d.downloaders) : ''}</td>
      <td>${d.mobile ? n(d.mobile) : ''}</td>
      <td>${d.newMacs ? n(d.newMacs) : ''}</td>
      <td>${d.activeMacs ? n(d.activeMacs) : ''}</td>
      <td>${d.dictations ? n(d.dictations) : ''}</td>
      <td>${d.minutes ? duration(d.minutes) : ''}</td>
      <td>${d.words ? n(d.words) : ''}</td>
    </tr>`).join('');

  const retention = s.retention.map((r) => `<li>
      <span>Dictent encore ${r.day === 1 ? 'le lendemain ou après' : `${r.day} jours après l'installation ou plus tard`}</span>
      <b>${r.cohort ? pct(r.kept, r.cohort) : ''}</b>
      <small>${r.cohort ? `${n(r.kept)} sur ${n(r.cohort)} Mac installés depuis ${r.day} jour${r.day > 1 ? 's' : ''} ou plus` : 'Pas encore de Mac assez ancien.'}</small>
    </li>`).join('');

  const macRows = s.macs.map((m) => `<tr>
      <th scope="row"><code>${esc(m.id)}</code></th>
      <td class="txt">${esc(shortDay(m.firstSeen.slice(0, 10)))}</td>
      <td class="txt">${esc(shortDay(m.lastSeen.slice(0, 10)))}</td>
      <td class="txt">${m.reports ? (m.lastDictation ? esc(shortDay(m.lastDictation)) : 'jamais') : '<span class="muted">app à jour requise</span>'}</td>
      <td>${m.activeDays ? n(m.activeDays) : ''}</td>
      <td>${m.dictations ? n(m.dictations) : ''}</td>
      <td>${m.minutes ? duration(m.minutes) : ''}</td>
      <td>${esc(m.version ?? '')}</td>
      <td><span class="plan plan-${m.plan === 'abonné' ? 'pro' : m.plan === 'essai' ? 'trial' : 'over'}">${esc(m.plan)}</span></td>
    </tr>`).join('');

  return `<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Ramage, chiffres</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<style>
@font-face { font-family: "DM Sans"; font-weight: 400 600; font-display: swap; src: url("/fonts/dmsans-latin.woff2") format("woff2"); }
@font-face { font-family: "Geist Mono"; font-weight: 400 500; font-display: swap; src: url("/fonts/geistmono-latin.woff2") format("woff2"); }
:root {
  color-scheme: light dark;
  --bg: #f3f5fa; --surface: #ffffff; --fg: #1e2433; --muted: #5b6478; --faint: #6f788d;
  --line: rgb(30 36 51 / 0.1); --voice: #4a5099; --voice-soft: rgb(74 80 153 / 0.12); --ok: #2a7f50;
  --shadow: 0 0 0 1px rgb(30 36 51 / 0.07), 0 1px 2px rgb(30 36 51 / 0.04), 0 6px 16px rgb(30 36 51 / 0.05);
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #161a24; --surface: #1f2433; --fg: #e8ebf3; --muted: #a3abbf; --faint: #8891a6;
    --line: rgb(255 255 255 / 0.09); --voice: #b4bbff; --voice-soft: rgb(180 187 255 / 0.14); --ok: #6bd590;
    --shadow: 0 0 0 1px rgb(255 255 255 / 0.07), 0 6px 16px rgb(0 0 0 / 0.3);
  }
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--fg); font: 15px/22px "DM Sans", -apple-system, system-ui, sans-serif;
  -webkit-font-smoothing: antialiased; }
::selection { background: var(--voice-soft); }
main { max-width: 1120px; margin: 0 auto; padding: 40px 24px 80px; }
header { display: flex; align-items: baseline; justify-content: space-between; gap: 16px; flex-wrap: wrap; margin-bottom: 28px; }
h1 { font-size: 28px; line-height: 34px; letter-spacing: -0.02em; font-weight: 600; margin: 0; }
h2 { font-size: 17px; line-height: 24px; font-weight: 600; margin: 0 0 4px; letter-spacing: -0.01em; }
.lede { color: var(--muted); margin: 0 0 16px; max-width: 70ch; }
.stamp { color: var(--muted); font-size: 13px; }
section { margin-top: 48px; }
.num, td, .figures strong, .series strong, .breakdown b, .retention b { font-family: "Geist Mono", ui-monospace, monospace;
  font-variant-numeric: tabular-nums; letter-spacing: -0.01em; }

/* Chiffres clés : une bande, pas des cartes. */
.figures { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); background: var(--surface); border-radius: 14px; box-shadow: var(--shadow); }
.figures div { padding: 18px 20px 20px; }
.figures div + div { border-left: 1px solid var(--line); }
.figures dt { color: var(--muted); font-size: 13px; }
.figures strong { display: block; font-size: 30px; line-height: 38px; font-weight: 500; margin: 4px 0 6px; }
.figures dd { margin: 0; color: var(--muted); font-size: 13px; line-height: 18px; }

/* Petites séries : une ligne de barres par mesure. */
.grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 16px; }
.series { margin: 0; background: var(--surface); border-radius: 14px; box-shadow: var(--shadow); padding: 16px 18px 12px; }
.series figcaption { display: flex; align-items: baseline; gap: 10px; margin-bottom: 12px; }
.series figcaption span { font-weight: 600; }
.series figcaption strong { margin-left: auto; font-size: 17px; font-weight: 500; }
.series small { color: var(--muted); font-size: 12px; white-space: nowrap; }
.series figcaption strong { white-space: nowrap; }
.plot { position: relative; height: 84px; border-bottom: 1px solid var(--line); }
.plot svg { width: 100%; height: 100%; display: block; fill: var(--voice); }
.plot rect:hover { fill: var(--fg); }
.plot .max { position: absolute; top: -2px; left: 0; font-size: 11px; color: var(--faint); background: var(--surface); padding-right: 6px; }
.axis { display: flex; justify-content: space-between; color: var(--faint); font-size: 11px; margin-top: 4px; }

/* Tableaux */
.table { background: var(--surface); border-radius: 14px; box-shadow: var(--shadow); overflow-x: auto; }
table { width: 100%; border-collapse: collapse; font-size: 14px; }
th, td { padding: 9px 14px; text-align: right; white-space: nowrap; }
thead th { position: sticky; top: 0; background: var(--surface); color: var(--muted); font-weight: 500; font-size: 12px; line-height: 16px;
  border-bottom: 1px solid var(--line); vertical-align: bottom; }
tbody th, thead th:first-child { text-align: left; }
tbody th { font-weight: 500; }
td.txt { font-family: "DM Sans", system-ui, sans-serif; letter-spacing: 0; }
tbody th span { color: var(--faint); font-weight: 400; display: inline-block; width: 3.2ch; }
tbody tr + tr { border-top: 1px solid var(--line); }
tbody tr:hover { background: var(--voice-soft); }
tr.today th { color: var(--voice); }
th:first-child, td:first-child { padding-left: 18px; }
th:last-child, td:last-child { padding-right: 18px; }
code { font-family: "Geist Mono", ui-monospace, monospace; font-size: 13px; }
.muted { color: var(--faint); font-family: "DM Sans", system-ui, sans-serif; }
.plan { font-family: "DM Sans", system-ui, sans-serif; font-size: 12px; padding: 2px 8px; border-radius: 999px; background: var(--voice-soft); color: var(--voice); }
.plan-pro { background: color-mix(in srgb, var(--ok) 16%, transparent); color: var(--ok); }
.plan-over { background: transparent; color: var(--faint); box-shadow: inset 0 0 0 1px var(--line); }

/* Rétention et provenance */
.split { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 16px; }
.panel { background: var(--surface); border-radius: 14px; box-shadow: var(--shadow); padding: 18px 20px; }
.retention { list-style: none; margin: 8px 0 0; padding: 0; display: grid; gap: 14px; }
.retention li { display: grid; grid-template-columns: 1fr auto; column-gap: 12px; }
.retention b { font-size: 20px; font-weight: 500; grid-row: span 2; align-self: center; }
.retention small { color: var(--muted); font-size: 13px; }
.sources { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px 24px; margin-top: 8px; }
.sources h3 { font-size: 13px; font-weight: 500; color: var(--muted); margin: 8px 0 6px; }
.breakdown { list-style: none; margin: 0; padding: 0; display: grid; gap: 6px; font-size: 14px; }
.breakdown li { display: grid; grid-template-columns: minmax(0, 1fr) 64px 3.5ch; align-items: center; gap: 10px; }
.breakdown span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.breakdown i { height: 6px; border-radius: 3px; background: linear-gradient(var(--voice), var(--voice)) no-repeat left / var(--w) 100%; }
.breakdown b { font-weight: 500; text-align: right; }
/* Installation : une étape par ligne, du clic au premier lancement. */
.funnel { list-style: none; margin: 0; padding: 4px 0; background: var(--surface); border-radius: 14px; box-shadow: var(--shadow); max-width: 560px; }
.funnel li { display: flex; justify-content: space-between; gap: 16px; padding: 10px 20px; }
.funnel li + li { border-top: 1px solid var(--line); }
.funnel b { font-family: "Geist Mono", ui-monospace, monospace; font-variant-numeric: tabular-nums; font-weight: 500; }
.empty { color: var(--muted); margin: 6px 0 0; }
.note { color: var(--muted); font-size: 13px; line-height: 19px; margin: 12px 0 0; max-width: 75ch; }

@media (max-width: 900px) {
  .figures { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .figures div + div { border-left: 0; }
  .figures div { border-top: 1px solid var(--line); }
  .figures div:nth-child(-n+2) { border-top: 0; }
  .figures div:nth-child(even) { border-left: 1px solid var(--line); }
  .grid, .split { grid-template-columns: 1fr; }
}
@media (max-width: 520px) {
  main { padding: 24px 16px 64px; }
  .figures { grid-template-columns: 1fr; }
  .figures div:nth-child(even) { border-left: 0; }
  .figures div:nth-child(2) { border-top: 1px solid var(--line); }
  .sources { grid-template-columns: 1fr; }
}
</style>
</head>
<body>
<main>
  <header>
    <h1>Ramage en chiffres</h1>
    <span class="stamp">Mis à jour à ${esc(updated)}. Rechargez la page pour actualiser.</span>
  </header>

  <dl class="figures">
    ${keyFigures.map(([label, value, detail]) => `<div><dt>${esc(label)}</dt><strong>${label === 'Temps dicté' ? esc(duration(t.minutesTotal)) : value == null ? '' : n(value)}</strong><dd>${esc(label === 'Temps dicté' ? `au total, ${detail}` : detail)}</dd></div>`).join('')}
  </dl>
  <p class="note">Une personne est comptée une fois par jour, sans cookie ni adresse IP conservée. ${n(t.robotClicks)} clics de robots déguisés en navigateur sont écartés de tous les chiffres.${t.githubDmg != null ? ` GitHub, lui, compte ${n(t.githubDmg)} DMG téléchargés depuis le premier publié, robots et vos propres essais compris.` : ''}</p>

  <section>
    <h2>Les 30 derniers jours</h2>
    <div class="grid">
      ${bars(s.series, 'downloads', 'Téléchargements depuis le site')}
      ${bars(s.series, 'newMacs', 'Nouveaux Mac')}
      ${bars(s.series, 'activeMacs', 'Mac qui ont dicté', n, t.activeMonth)}
      ${bars(s.series, 'minutes', 'Temps dicté', duration)}
    </div>
    ${anyUsage ? '' : `<p class="note">L'usage remonte des Mac qui ont la nouvelle version de Ramage : chaque jour, l'app envoie le nombre de dictées, leur durée et le nombre de mots, jamais le texte. Elle renvoie aussi les durées des 30 derniers jours qu'elle a gardées en local.</p>`}
  </section>

  <section>
    <h2>Installation</h2>
    <p class="lede">Sur 30 jours, du clic sur le site jusqu'au premier lancement depuis Applications.</p>
    <ol class="funnel">
      ${[
        ['Ont cliqué « Installer »', s.series.reduce((sum, d) => sum + d.downloaders, 0)],
        ["Ont ouvert l'app depuis le DMG", s.install.opened],
        ['Copie dans Applications réussie', s.install.installed],
        ['Copie échouée au moins une fois', s.install.failed],
        ['Premier lancement depuis Applications', s.install.firstLaunch],
      ].map(([label, value]) => `<li><span>${esc(label)}</span><b>${n(value)}</b></li>`).join('')}
    </ol>
    <p class="note">${s.install.since ? `Depuis le ${esc(shortDay(s.install.since.slice(0, 10)))}, les étapes du DMG remontent.` : `Les étapes du DMG remonteront avec la prochaine version de Ramage. D'ici là, seuls le clic et le premier lancement sont connus.`} Un Mac installé à la main (glissé dans Applications) passe directement au premier lancement.</p>
  </section>

  <section>
    <h2>Jour par jour</h2>
    <p class="lede">Une personne qui clique plusieurs fois le même jour compte pour un visiteur. Les Mac qui ont dicté sont comptés à leur heure locale.</p>
    <div class="table">
      <table>
        <thead><tr>
          <th scope="col">Jour</th><th scope="col">Clics<br>Mac</th><th scope="col">Visiteurs<br>Mac</th><th scope="col">Clics<br>téléphone</th>
          <th scope="col">Nouveaux<br>Mac</th><th scope="col">Mac qui<br>dictent</th><th scope="col">Dictées</th><th scope="col">Temps<br>dicté</th><th scope="col">Mots</th>
        </tr></thead>
        <tbody>${dayRows}</tbody>
      </table>
    </div>
  </section>

  <section class="split">
    <div class="panel">
      <h2>Rétention</h2>
      ${anyUsage ? `<ul class="retention">${retention}</ul>` : `<p class="empty">Elle s'affichera quand des Mac à jour auront remonté quelques jours d'usage.</p>`}
      <p class="note">${n(t.everDictated)} des ${n(t.macs)} Mac installés ont dicté au moins une fois depuis qu'ils remontent leur usage (${n(t.reportingMacs)} le font).</p>
    </div>
    <div class="panel">
      <h2>D'où viennent les téléchargements</h2>
      <div class="sources">
        <div><h3>Bouton</h3>${list(s.sources.button, 'Aucun clic encore.')}</div>
        <div><h3>Site précédent</h3>${list(s.sources.referrer, 'Aucun clic encore.', 'accès direct')}</div>
        <div><h3>Pays ou fuseau horaire</h3>${list(s.sources.country.map((r) => ({ ...r, key: r.key.replace(/_/g, ' ') })), 'Aucun clic encore.')}</div>
        <div><h3>Langue de la page</h3>${list(s.sources.lang, 'Aucun clic encore.')}</div>
      </div>
    </div>
  </section>

  <section>
    <h2>Mac un par un</h2>
    <p class="lede">${n(t.macs)} Mac ont ouvert Ramage au moins une fois. L'identifiant est une empreinte anonyme du Mac.${t.testDevices ? ` Les ${n(t.testDevices)} Mac de test (autotest de la CI à chaque compilation) sont exclus de tous les chiffres.` : ''}</p>
    <div class="table">
      <table>
        <thead><tr>
          <th scope="col">Mac</th><th scope="col">Installé</th><th scope="col">Dernier<br>contact</th><th scope="col">Dernière<br>dictée</th>
          <th scope="col">Jours<br>dictés</th><th scope="col">Dictées</th><th scope="col">Temps<br>dicté</th><th scope="col">Version</th><th scope="col">Statut</th>
        </tr></thead>
        <tbody>${macRows || '<tr><td colspan="9" class="muted" style="text-align:left">Aucun Mac pour l\'instant.</td></tr>'}</tbody>
      </table>
    </div>
  </section>
</main>
</body>
</html>`;
}

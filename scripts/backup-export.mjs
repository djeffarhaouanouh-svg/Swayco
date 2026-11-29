#!/usr/bin/env node
/**
 * Export complet de la base, dans des fichiers que TU gardes.
 *
 * Pourquoi : les sauvegardes Supabase dépendent du plan souscrit, et surtout
 * aucune restauration n'a jamais été essayée — on ne sait donc pas si elles
 * fonctionnent. Ce script ne remplace pas une vraie sauvegarde gérée, mais il
 * garantit qu'une copie des données existe ailleurs que chez l'hébergeur, et
 * qu'elle est lisible sans aucun outil particulier (du JSON).
 *
 * Il lit par l'API REST avec la clé service role, donc :
 *   * aucun mot de passe de base de données n'est nécessaire ;
 *   * le RLS est contourné, donc TOUTES les lignes sortent.
 *
 * ── Usage ───────────────────────────────────────────────────────────────────
 *
 *   $env:SUPABASE_URL = "https://xxxx.supabase.co"
 *   $env:SUPABASE_SERVICE_ROLE_KEY = "<la cle service role>"
 *   node scripts/backup-export.mjs
 *
 * Options :
 *   --out <dossier>    destination (defaut : ./backups/<horodatage>)
 *   --tables a,b,c     n'exporter que celles-ci
 *   --page <n>         lignes par requete (defaut 1000, le plafond PostgREST)
 *   --storage          TELECHARGER les fichiers (photos, vocaux). Sans ce
 *                      drapeau, le script se contente de les INVENTORIER :
 *                      nombre de fichiers et poids par bucket, sans rien
 *                      telecharger. Utile pour savoir ce que ca represente
 *                      avant de lancer un transfert qui peut peser des Go.
 *   --no-tables        ne faire que le Storage
 *
 * ── Où trouver la clé ───────────────────────────────────────────────────────
 *
 * Supabase → Settings → API → « service_role ». Elle contourne toutes les
 * protections : ne jamais la commiter, ne jamais la mettre dans l'app.
 *
 * ── Pourquoi le Storage compte particulièrement ─────────────────────────────
 *
 * Vérifié dans la console Supabase le 2026-11-29, onglet Database → Backups :
 *
 *   « Storage objects are not included. Database backups do not include
 *     objects stored via the Storage API […]. Restoring an old backup does
 *     not restore objects that have been deleted since then. »
 *
 * Autrement dit : les sauvegardes quotidiennes de Supabase couvrent les
 * TABLES, pas les FICHIERS. Les photos de profil, les messages vocaux, les
 * intros audio et les selfies de vérification ne sont sauvegardés NULLE PART.
 * Pour une application sociale, c'est la moitié du contenu — et la base
 * restaurée ne contiendrait plus que des liens morts.
 *
 * C'est exactement le trou que `--storage` comble.
 *
 * ── Ce que le script NE fait toujours pas ───────────────────────────────────
 *
 *   * il n'exporte pas le schéma (tables, policies, fonctions) — celui-ci vit
 *     dans supabase/migrations/, mais ATTENTION : ces fichiers sont en retard
 *     sur la base réelle (voir supabase/README.md) ;
 *   * il n'exporte pas auth.users : l'API REST n'y donne pas accès. Les
 *     comptes eux-mêmes ne sont donc PAS dans cette copie, seulement les
 *     profils publics. Les utilisateurs ne pourraient pas se reconnecter à
 *     partir de cette seule copie.
 *
 * Autrement dit : c'est un filet, pas une stratégie complète. Le lire comme
 * tel.
 */

import { writeFile, mkdir } from 'node:fs/promises';
import { join } from 'node:path';

/** Les tables de `public` à exporter, dans un ordre lisible. */
const DEFAULT_TABLES = [
  'profiles',
  'messages',
  'friendships',
  'blocked_users',
  'likes',
  'conversation_reads',
  'message_reactions',
  'incoming_calls',
  'scheduled_calls',
  'reports',
  'notification_targets',
  'chat_groups',
  'chat_group_members',
  'chat_quizzes',
  'official_posts',
  'official_messages',
  'profile_views',
  'profile_view_settings',
  'profile_verifications',
  'saved_profiles',
  'voice_dubs',
  'waves',
  'boost_purchases',
  'special_message_usage',
  'country_open',
  'country_waitlist',
  'app_config',
  'ai_personas',
  'ai_levels',
  'ai_actions',
  'ai_exempt_emails',
  'guest_invites',
  'notif_log',
  'live_notify_log',
];

function arg(name, fallback = null) {
  const i = process.argv.indexOf(`--${name}`);
  return i !== -1 && process.argv[i + 1] ? process.argv[i + 1] : fallback;
}

function die(message) {
  console.error(`\n  ✗ ${message}\n`);
  process.exit(1);
}

const url = (process.env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
const key = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();

if (!url) die('SUPABASE_URL manquante.');
if (!key) die('SUPABASE_SERVICE_ROLE_KEY manquante (Settings → API → service_role).');
if (key.startsWith('sb_publishable_') || key.includes('anon')) {
  die(
    'Cette clé ressemble à la clé PUBLIABLE, pas à la clé service role.\n' +
    '    Avec elle le RLS s\'applique et l\'export serait silencieusement VIDE\n' +
    '    ou partiel — le pire des cas pour une sauvegarde.',
  );
}

const wantStorage = process.argv.includes('--storage');
const noTables = process.argv.includes('--no-tables');
const pageSize = Number(arg('page', '1000')) || 1000;
const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
const outDir = arg('out', join('backups', stamp));
const tables = (arg('tables') || '').trim()
  ? arg('tables').split(',').map((t) => t.trim()).filter(Boolean)
  : DEFAULT_TABLES;

/** Lit une table entière, page par page (PostgREST plafonne à 1000 par appel). */
async function dumpTable(table) {
  const rows = [];
  for (let from = 0; ; from += pageSize) {
    const to = from + pageSize - 1;
    const res = await fetch(`${url}/rest/v1/${table}?select=*`, {
      headers: {
        apikey: key,
        Authorization: `Bearer ${key}`,
        Range: `${from}-${to}`,
        'Range-Unit': 'items',
      },
    });
    if (res.status === 404 || res.status === 400) {
      // Table absente de CE projet : on le signale sans arrêter l'export.
      return { rows: null, skipped: `${res.status}` };
    }
    if (!res.ok) {
      throw new Error(`${table}: HTTP ${res.status} ${(await res.text()).slice(0, 200)}`);
    }
    const page = await res.json();
    rows.push(...page);
    if (page.length < pageSize) break;
  }
  return { rows, skipped: null };
}

/** Les buckets du projet. */
async function listBuckets() {
  const res = await fetch(`${url}/storage/v1/bucket`, {
    headers: { apikey: key, Authorization: `Bearer ${key}` },
  });
  if (!res.ok) throw new Error(`buckets: HTTP ${res.status}`);
  return res.json();
}

/**
 * Tous les objets d'un bucket, dossiers compris.
 *
 * L'API `list` ne descend pas d'elle-même : une entrée sans `id` est un
 * dossier, qu'il faut redemander avec son préfixe. D'où la récursion.
 */
async function listObjects(bucket, prefix = '') {
  const out = [];
  for (let offset = 0; ; offset += 100) {
    const res = await fetch(`${url}/storage/v1/object/list/${bucket}`, {
      method: 'POST',
      headers: {
        apikey: key,
        Authorization: `Bearer ${key}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ prefix, limit: 100, offset }),
    });
    if (!res.ok) throw new Error(`${bucket}: HTTP ${res.status}`);
    const page = await res.json();
    for (const entry of page) {
      const path = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.id === null || entry.id === undefined) {
        out.push(...(await listObjects(bucket, path)));
      } else {
        out.push({ path, size: entry.metadata?.size ?? 0 });
      }
    }
    if (page.length < 100) break;
  }
  return out;
}

async function dumpStorage(manifest, download) {
  console.log('\n  Storage');
  let buckets;
  try {
    buckets = await listBuckets();
  } catch (e) {
    console.log(`  ✗ buckets illisibles : ${e.message}`);
    manifest.storage = { error: String(e.message) };
    return 1;
  }

  manifest.storage = { downloaded: download, buckets: {} };
  let failures = 0;

  for (const b of buckets) {
    process.stdout.write(`  ${b.name.padEnd(26)}`);
    try {
      const objects = await listObjects(b.name);
      const bytes = objects.reduce((n, o) => n + (Number(o.size) || 0), 0);
      const mo = (bytes / 1024 / 1024).toFixed(1);
      manifest.storage.buckets[b.name] = {
        files: objects.length,
        megabytes: Number(mo),
        public: b.public === true,
      };

      if (!download) {
        console.log(`${String(objects.length).padStart(7)} fichiers  ${mo} Mo  (inventaire seul)`);
        continue;
      }

      let done = 0;
      for (const o of objects) {
        const r = await fetch(
          `${url}/storage/v1/object/${b.name}/${o.path.split('/').map(encodeURIComponent).join('/')}`,
          { headers: { apikey: key, Authorization: `Bearer ${key}` } },
        );
        if (!r.ok) continue;
        const dest = join(outDir, 'storage', b.name, ...o.path.split('/'));
        await mkdir(join(dest, '..'), { recursive: true });
        await writeFile(dest, Buffer.from(await r.arrayBuffer()));
        done += 1;
      }
      manifest.storage.buckets[b.name].downloaded = done;
      const missed = objects.length - done;
      console.log(
        `${String(done).padStart(7)} / ${objects.length} fichiers  ${mo} Mo` +
        (missed > 0 ? `  ✗ ${missed} manquants` : ''),
      );
      if (missed > 0) failures += 1;
    } catch (e) {
      failures += 1;
      console.log(`✗ ${e.message}`);
      manifest.storage.buckets[b.name] = { error: String(e.message) };
    }
  }
  return failures;
}

async function main() {
  await mkdir(outDir, { recursive: true });
  console.log(`\n  Export de ${url}`);
  console.log(`  Destination : ${outDir}\n`);

  const manifest = {
    exported_at: new Date().toISOString(),
    source: url,
    tables: {},
    // Ce que l'export NE contient pas : écrit dans le fichier lui-même, pour
    // que quiconque le retrouve dans deux ans sache ce qui manque.
    not_included: [
      'auth.users (comptes) — inaccessible par l\'API REST : les utilisateurs '
        + 'ne pourraient pas se reconnecter à partir de cette seule copie',
      'schéma : tables, policies, fonctions, triggers',
      ...(wantStorage ? [] : ['Storage (photos, vocaux) — relancer avec --storage']),
    ],
  };

  let failures = 0;
  if (noTables) console.log('  (tables ignorées : --no-tables)');
  for (const table of (noTables ? [] : tables)) {
    process.stdout.write(`  ${table.padEnd(26)}`);
    try {
      const { rows, skipped } = await dumpTable(table);
      if (rows === null) {
        console.log(`— absente (${skipped})`);
        manifest.tables[table] = { skipped: true };
        continue;
      }
      await writeFile(
        join(outDir, `${table}.json`),
        JSON.stringify(rows, null, 2),
        'utf8',
      );
      console.log(`${String(rows.length).padStart(7)} lignes`);
      manifest.tables[table] = { rows: rows.length };
    } catch (e) {
      failures += 1;
      console.log(`✗ ${e.message}`);
      manifest.tables[table] = { error: String(e.message) };
    }
  }

  // Le Storage N'EST PAS couvert par les sauvegardes Supabase (constaté dans
  // leur console : « Storage objects are not included »). Sans `--storage` on
  // se contente de l'inventorier, pour que le poids soit connu avant de
  // lancer un transfert qui peut peser des gigaoctets.
  failures += await dumpStorage(manifest, wantStorage);

  await writeFile(
    join(outDir, '_manifest.json'),
    JSON.stringify(manifest, null, 2),
    'utf8',
  );

  const total = Object.values(manifest.tables)
    .reduce((n, t) => n + (t.rows || 0), 0);
  console.log(`\n  ${total} lignes écrites dans ${outDir}`);
  if (!wantStorage) {
    console.log('  Les fichiers (photos, vocaux) ont seulement été inventoriés.');
    console.log('  Pour les télécharger : --storage');
  }
  if (failures > 0) {
    // Sortie non nulle : une sauvegarde partielle qui se croit complète est
    // plus dangereuse qu'une sauvegarde absente.
    console.error(`  ✗ ${failures} echec(s) — export INCOMPLET\n`);
    process.exit(1);
  }
  console.log('  ✓ terminé\n');
}

main().catch((e) => die(e.stack || e.message));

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
 *
 * ── Où trouver la clé ───────────────────────────────────────────────────────
 *
 * Supabase → Settings → API → « service_role ». Elle contourne toutes les
 * protections : ne jamais la commiter, ne jamais la mettre dans l'app.
 *
 * ── Ce que le script NE fait pas ────────────────────────────────────────────
 *
 *   * il n'exporte pas le schéma (tables, policies, fonctions) — celui-ci vit
 *     dans supabase/migrations/, mais ATTENTION : ces fichiers sont en retard
 *     sur la base réelle (voir supabase/README.md) ;
 *   * il n'exporte pas les fichiers du Storage (photos, vocaux) ;
 *   * il n'exporte pas auth.users : l'API REST n'y donne pas accès. Les
 *     comptes eux-mêmes ne sont donc PAS dans cette copie, seulement les
 *     profils publics.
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
      'auth.users (comptes) — inaccessible par l\'API REST',
      'Storage (photos, vocaux, intros)',
      'schéma : tables, policies, fonctions, triggers',
    ],
  };

  let failures = 0;
  for (const table of tables) {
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

  await writeFile(
    join(outDir, '_manifest.json'),
    JSON.stringify(manifest, null, 2),
    'utf8',
  );

  const total = Object.values(manifest.tables)
    .reduce((n, t) => n + (t.rows || 0), 0);
  console.log(`\n  ${total} lignes écrites dans ${outDir}`);
  if (failures > 0) {
    // Sortie non nulle : une sauvegarde partielle qui se croit complète est
    // plus dangereuse qu'une sauvegarde absente.
    console.error(`  ✗ ${failures} table(s) en échec — export INCOMPLET\n`);
    process.exit(1);
  }
  console.log('  ✓ terminé\n');
}

main().catch((e) => die(e.stack || e.message));

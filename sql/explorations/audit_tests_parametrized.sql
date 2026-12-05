-- Exploration · Variante paramétrée des tests (table TEST_PARAMS, sévérité numérique,
--      test « utilisateur inhabituel »). Non branchée sur l'application.

USE ROLE SYSADMIN;
USE WAREHOUSE AUDIT_WH;
USE SCHEMA AUDIT_DEMO.LEDGER;

CREATE OR REPLACE TABLE TEST_PARAMS (param STRING, value NUMBER(15,4));
INSERT INTO TEST_PARAMS VALUES
  ('heure_debut', 7), ('heure_fin', 20),
  ('rond_modulo', 1000), ('rond_min', 10000),
  ('seuil_approbation', 50000), ('seuil_marge', 0.05),
  ('compte_rare_pct', 0.05),
  ('user_part_max', 0.02), ('user_min_ecritures', 50);

-- Une ligne, une colonne par paramètre : plus lisible dans les tests
CREATE OR REPLACE VIEW V_PARAMS AS
SELECT
  MAX(IFF(param = 'heure_debut', value, NULL))        AS heure_debut,
  MAX(IFF(param = 'heure_fin', value, NULL))          AS heure_fin,
  MAX(IFF(param = 'rond_modulo', value, NULL))        AS rond_modulo,
  MAX(IFF(param = 'rond_min', value, NULL))           AS rond_min,
  MAX(IFF(param = 'seuil_approbation', value, NULL))  AS seuil_approbation,
  MAX(IFF(param = 'seuil_marge', value, NULL))        AS seuil_marge,
  MAX(IFF(param = 'compte_rare_pct', value, NULL))    AS compte_rare_pct,
  MAX(IFF(param = 'user_part_max', value, NULL))      AS user_part_max,
  MAX(IFF(param = 'user_min_ecritures', value, NULL)) AS user_min_ecritures
FROM TEST_PARAMS;

-- Temps. DAYOFWEEKISO renvoie 1 (lundi) à 7 (dimanche) quel que soit WEEK_START.
CREATE OR REPLACE VIEW V_TEST_TEMPS AS
SELECT je.entry_id, 'T_TEMPS' AS test_code,
       IFF(DAYOFWEEKISO(je.entry_ts) IN (6, 7), 'Saisie le week-end', 'Saisie hors horaires') AS motif,
       IFF(DAYOFWEEKISO(je.entry_ts) IN (6, 7)
           AND (HOUR(je.entry_ts) < p.heure_debut OR HOUR(je.entry_ts) >= p.heure_fin), 2, 1) AS severite
FROM JOURNAL_ENTRIES je CROSS JOIN V_PARAMS p
WHERE je.is_manual  -- les traitements batch de nuit sont normaux
  AND (DAYOFWEEKISO(je.entry_ts) IN (6, 7)
       OR HOUR(je.entry_ts) < p.heure_debut
       OR HOUR(je.entry_ts) >= p.heure_fin);

-- Montant rond
CREATE OR REPLACE VIEW V_TEST_ROND AS
SELECT je.entry_id, 'T_ROND' AS test_code,
       'Montant rond : ' || je.amount AS motif, 1 AS severite
FROM JOURNAL_ENTRIES je CROSS JOIN V_PARAMS p
WHERE MOD(je.amount, p.rond_modulo) = 0
  AND je.amount >= p.rond_min;

-- Juste sous le seuil d'approbation
CREATE OR REPLACE VIEW V_TEST_SEUIL AS
SELECT je.entry_id, 'T_SEUIL' AS test_code,
       'Montant ' || je.amount || ' juste sous le seuil de ' || p.seuil_approbation AS motif,
       2 AS severite
FROM JOURNAL_ENTRIES je CROSS JOIN V_PARAMS p
WHERE je.amount >= p.seuil_approbation * (1 - p.seuil_marge)
  AND je.amount <  p.seuil_approbation;

-- Compte rarement mouvementé : seuil relatif, pas absolu
CREATE OR REPLACE VIEW V_TEST_COMPTE_RARE AS
WITH freq AS (
  SELECT account_number, COUNT(*) AS nb,
         PERCENT_RANK() OVER (ORDER BY COUNT(*)) AS pr
  FROM JOURNAL_ENTRIES
  GROUP BY account_number
)
SELECT je.entry_id, 'T_COMPTE_RARE' AS test_code,
       'Compte peu mouvementé : ' || je.account_number || ' (' || f.nb || ' écritures)' AS motif,
       1 AS severite
FROM JOURNAL_ENTRIES je
JOIN freq f ON f.account_number = je.account_number
CROSS JOIN V_PARAMS p
WHERE f.pr <= p.compte_rare_pct;

-- Utilisateur inhabituel, calculé sur les seules écritures manuelles :
-- sur toutes les lignes, les flux automatiques écrasent les volumes
-- et chaque humain paraîtrait inhabituel sur les gros comptes.
CREATE OR REPLACE VIEW V_TEST_USER_INHABITUEL AS
WITH manuelles AS (
  SELECT * FROM JOURNAL_ENTRIES WHERE is_manual
), paires AS (
  SELECT user_id, account_number, COUNT(*) AS nb_paire
  FROM manuelles GROUP BY user_id, account_number
), comptes AS (
  SELECT account_number, COUNT(*) AS nb_compte
  FROM manuelles GROUP BY account_number
)
SELECT je.entry_id, 'T_USER_INHABITUEL' AS test_code,
       'Utilisateur rarement vu sur le compte ' || je.account_number AS motif,
       2 AS severite
FROM manuelles je
JOIN paires pa ON pa.user_id = je.user_id AND pa.account_number = je.account_number
JOIN comptes c ON c.account_number = je.account_number
CROSS JOIN V_PARAMS p
WHERE c.nb_compte >= p.user_min_ecritures
  AND pa.nb_paire / c.nb_compte <= p.user_part_max;

-- Tout rassembler
CREATE OR REPLACE VIEW V_ALL_TESTS AS
          SELECT * FROM V_TEST_TEMPS
UNION ALL SELECT * FROM V_TEST_ROND
UNION ALL SELECT * FROM V_TEST_SEUIL
UNION ALL SELECT * FROM V_TEST_COMPTE_RARE
UNION ALL SELECT * FROM V_TEST_USER_INHABITUEL;


SELECT test_code,
       COUNT(*) AS nb_alertes,
       ROUND(100 * COUNT(*) / (SELECT COUNT(*) FROM JOURNAL_ENTRIES), 2) AS pct_population
FROM V_ALL_TESTS
GROUP BY test_code
ORDER BY nb_alertes DESC;

-- Give to cortex
WITH par_test AS (
  SELECT entry_id, test_code, MAX(severite) AS severite
  FROM V_ALL_TESTS
  GROUP BY entry_id, test_code
)
SELECT entry_id,
       COUNT(*)      AS nb_tests,
       SUM(severite) AS score,
       LISTAGG(test_code, ', ') WITHIN GROUP (ORDER BY test_code) AS tests
FROM par_test
GROUP BY entry_id
ORDER BY score DESC, nb_tests DESC
LIMIT 10;

SELECT * FROM JOURNAL_ENTRIES LIMIT 10;
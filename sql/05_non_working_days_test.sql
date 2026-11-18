-- 05 · Test « jours non ouvrés », au niveau de la pièce : jours fériés français,
--      week-ends, saisies avant 7 h ou à partir de 21 h. Saisies manuelles uniquement.

CREATE OR REPLACE TABLE JOURS_FERIES (
    DATE_FERIE DATE,
    LIBELLE    VARCHAR
);

INSERT INTO JOURS_FERIES VALUES
    ('2025-01-01', 'Jour de l''An'),
    ('2025-04-21', 'Lundi de Pâques'),
    ('2025-05-01', 'Fête du Travail'),
    ('2025-05-08', 'Victoire 1945'),
    ('2025-05-29', 'Ascension'),
    ('2025-06-09', 'Lundi de Pentecôte'),
    ('2025-07-14', 'Fête nationale'),
    ('2025-08-15', 'Assomption'),
    ('2025-11-01', 'Toussaint'),
    ('2025-11-11', 'Armistice 1918'),
    ('2025-12-25', 'Noël'),
    ('2026-01-01', 'Jour de l''An'),
    ('2026-04-06', 'Lundi de Pâques'),
    ('2026-05-01', 'Fête du Travail'),
    ('2026-05-08', 'Victoire 1945'),
    ('2026-05-14', 'Ascension'),
    ('2026-05-25', 'Lundi de Pentecôte'),
    ('2026-07-14', 'Fête nationale'),
    ('2026-08-15', 'Assomption'),
    ('2026-11-01', 'Toussaint'),
    ('2026-11-11', 'Armistice 1918'),
    ('2026-12-25', 'Noël');



CREATE OR REPLACE VIEW V_TEST_JOURS AS
WITH pieces AS (
    -- Une ligne par pièce : une écriture suspecte ne compte qu'une fois
    SELECT
        PIECE_ID,
        MIN(ENTRY_TS)                                             AS ENTRY_TS,
        MIN(USER_ID)                                              AS USER_ID,   -- un seul utilisateur par pièce
        SUM(CASE WHEN DEBIT_CREDIT = 'D' THEN AMOUNT ELSE 0 END)  AS MONTANT_DEBIT
    FROM JOURNAL_ENTRIES
    WHERE USER_ID NOT LIKE 'BATCH%'          -- saisies manuelles uniquement
    GROUP BY PIECE_ID
)
SELECT
    p.PIECE_ID,
    'Jours et heures non ouvrés' AS TEST,
    CASE
        WHEN f.DATE_FERIE IS NOT NULL         THEN 'Saisie un jour férié (' || f.LIBELLE || ')'
        WHEN DAYOFWEEKISO(p.ENTRY_TS) = 6     THEN 'Saisie un samedi'
        WHEN DAYOFWEEKISO(p.ENTRY_TS) = 7     THEN 'Saisie un dimanche'
        ELSE 'Saisie hors heures (' || TO_CHAR(p.ENTRY_TS, 'HH24:MI') || ')'
    END AS MOTIF,
    p.ENTRY_TS,
    p.USER_ID,
    p.MONTANT_DEBIT
FROM pieces p
LEFT JOIN JOURS_FERIES f
       ON f.DATE_FERIE = p.ENTRY_TS::DATE
WHERE f.DATE_FERIE IS NOT NULL                        -- jour férié
   OR DAYOFWEEKISO(p.ENTRY_TS) IN (6, 7)              -- samedi, dimanche
   OR HOUR(p.ENTRY_TS) < 7 OR HOUR(p.ENTRY_TS) >= 21; -- hors heures ouvrées

-- la pièce du 1er janvier doit ressortir
SELECT * FROM V_TEST_JOURS WHERE PIECE_ID = 'AC-2025-000001';
SELECT * FROM V_TEST_JOURS;
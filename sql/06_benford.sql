-- 06 · Loi de Benford sur le premier chiffre des montants :
--      Z-score par chiffre et MAD global (seuils de Nigrini).

WITH prep AS (
    SELECT
        REGEXP_SUBSTR(ABS(AMOUNT)::VARCHAR, '[1-9]')::INT AS first_digit
    FROM JOURNAL_ENTRIES
    WHERE AMOUNT IS NOT NULL
      AND ABS(AMOUNT) >= 10                         -- [1] exclut les petits montants
),

digits AS (                                         -- [2] les 9 chiffres, même absents des données
    SELECT column1 AS d
    FROM VALUES (1), (2), (3), (4), (5), (6), (7), (8), (9)
),

counts AS (
    SELECT
        dg.d AS first_digit,
        COUNT(p.first_digit) AS nbr_occurrences,    -- 0 si le chiffre n'apparaît jamais
        CAST(SUM(COUNT(p.first_digit)) OVER () AS FLOAT) AS n
    FROM digits dg
    LEFT JOIN prep p ON p.first_digit = dg.d
    GROUP BY dg.d
),

stats AS (                                          -- [3] tout en proportions (0 à 1)
    SELECT
        first_digit,
        nbr_occurrences,
        n,
        nbr_occurrences / n AS p_obs,
        LOG(10, 1 + 1.0 / first_digit) AS p_exp
    FROM counts
),

tests AS (
    SELECT
        *,
        -- [4] Z-score : écart rapporté à la variation normale due au hasard
        GREATEST(ABS(p_obs - p_exp) - 1 / (2 * n), 0)
            / SQRT(p_exp * (1 - p_exp) / n) AS z,
        -- [5] MAD : écart moyen sur les 9 chiffres
        AVG(ABS(p_obs - p_exp)) OVER () AS mad
    FROM stats
)

SELECT
    first_digit,
    nbr_occurrences,
    ROUND(p_obs * 100, 2)               AS pct_observe,
    ROUND(p_exp * 100, 2)               AS pct_benford,
    ROUND((p_obs - p_exp) * 100, 2)     AS ecart_pts,   -- signé : positif = chiffre sur-représenté
    ROUND(z, 2)                         AS z_score,
    CASE WHEN z > 1.96 THEN 'Écart significatif' ELSE 'Conforme' END AS diagnostic_chiffre,
    ROUND(mad, 4)                       AS mad,
    CASE
        WHEN mad <= 0.006 THEN 'Conformité forte'
        WHEN mad <= 0.012 THEN 'Conformité acceptable'
        WHEN mad <= 0.015 THEN 'Conformité limite'
        ELSE 'Non conforme'
    END                                 AS diagnostic_global
FROM tests
ORDER BY first_digit;

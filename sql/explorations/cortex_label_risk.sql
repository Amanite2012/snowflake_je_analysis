-- Exploration · Cortex : niveau de risque d'un libellé d'écriture (LOW / MEDIUM / HIGH).

SELECT
    ENTRY_ID,
    LABEL,
    AI_COMPLETE(
        MODEL => 'llama3.1-8b',
        PROMPT => CONCAT(
            'You are an auditor. ',
            'Analyze this journal entry label. ',
            'Return only one word: LOW, MEDIUM, or HIGH. ',
            'HIGH means vague, generic, unusual, or requiring further investigation. ',
            'Label: ', LABEL
        )
    ) AS RISK_LEVEL
FROM JOURNAL_ENTRIES
WHERE LABEL IS NOT NULL;
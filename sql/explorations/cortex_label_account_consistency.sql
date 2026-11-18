-- Exploration · Cortex : cohérence entre le compte et le libellé
--      (NORMAL / VAGUE / INCOHERENT), prompt en français puis en anglais.

SELECT
    ENTRY_ID,

    SNOWFLAKE.CORTEX.COMPLETE(
        'llama3.1-8b',
        CONCAT(
            'Compte : ',
            ACCOUNT_NUMBER,
            ' ',
            ACCOUNT_LABEL,

            '. Libellé écriture : ',
            LABEL,

            '. Réponds uniquement par NORMAL, VAGUE ou INCOHERENT.'
        )
    ) AS RESULT

FROM JOURNAL_ENTRIES

WHERE LABEL IS NOT NULL

LIMIT 20;


-- Test
SELECT
    ENTRY_ID,
    LABEL,
    ACCOUNT_LABEL,

    SNOWFLAKE.CORTEX.COMPLETE(
        'llama3.1-8b',
        CONCAT(
            'Account: ', ACCOUNT_LABEL,
            '. Journal entry label: ', LABEL,
            '. Return ONLY one word: NORMAL, VAGUE or INCOHERENT.'
        )
    ) AS RESULT

FROM JOURNAL_ENTRIES

WHERE LABEL IS NOT NULL

LIMIT 10;
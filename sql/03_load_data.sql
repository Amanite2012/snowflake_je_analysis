-- 03 · Chargement du grand livre : stage, table JOURNAL_ENTRIES, COPY INTO,
--      puis contrôles d'exhaustivité et d'équilibre débit / crédit par pièce.
--      Le CSV est déposé dans @ledger_stage (Snowsight ou PUT) avant le COPY INTO.

USE ROLE SYSADMIN;
USE WAREHOUSE AUDIT_WH;
CREATE DATABASE IF NOT EXISTS AUDIT_DEMO;
CREATE SCHEMA IF NOT EXISTS AUDIT_DEMO.LEDGER;
USE SCHEMA AUDIT_DEMO.LEDGER;

CREATE OR REPLACE FILE FORMAT csv_ff
  TYPE = CSV
  FIELD_DELIMITER = ','          -- ';' si ton CSV sort d'un Excel français
  SKIP_HEADER = 1
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  NULL_IF = ('', 'NULL')
  EMPTY_FIELD_AS_NULL = TRUE
  DATE_FORMAT = 'YYYY-MM-DD'
  TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS'
  ENCODING = 'UTF8';

CREATE OR REPLACE STAGE ledger_stage FILE_FORMAT = csv_ff;

LIST @ledger_stage;

SELECT t.$1, t.$2, t.$3, t.$4, t.$5, t.$6
FROM @ledger_stage (FILE_FORMAT => 'csv_ff') t
LIMIT 10;

CREATE OR REPLACE TABLE JOURNAL_ENTRIES (
  entry_id        NUMBER(10,0)  NOT NULL,
  piece_id        VARCHAR(20)   NOT NULL,  -- numéro de pièce
  posting_date    DATE          NOT NULL,  -- date comptable
  entry_ts        TIMESTAMP_NTZ NOT NULL,  -- date et heure de saisie
  account_number  VARCHAR(10)   NOT NULL,  -- texte : garde les zéros
  account_label   VARCHAR(100),
  amount          NUMBER(15,2)  NOT NULL,  -- jamais FLOAT
  debit_credit    CHAR(1)       NOT NULL,  -- 'D' ou 'C'
  user_id         VARCHAR(30)   NOT NULL,
  label           VARCHAR(255),
  is_manual       BOOLEAN
);

-- Simulation : liste les erreurs sans rien écrire
COPY INTO JOURNAL_ENTRIES FROM @ledger_stage
  VALIDATION_MODE = RETURN_ERRORS;

-- Chargement réel, qui s'arrête à la première ligne invalide
COPY INTO JOURNAL_ENTRIES FROM @ledger_stage
  ON_ERROR = ABORT_STATEMENT;

  -- Exhaustivité : doit égaler le nombre de lignes du CSV, en-tête exclu
SELECT COUNT(*) FROM JOURNAL_ENTRIES;

-- Équilibre par pièce : doit renvoyer zéro ligne
SELECT piece_id,
       SUM(IFF(debit_credit = 'D', amount, 0)) AS total_debit,
       SUM(IFF(debit_credit = 'C', amount, 0)) AS total_credit
FROM JOURNAL_ENTRIES
GROUP BY piece_id
HAVING total_debit <> total_credit;

-- Types réellement créés
DESCRIBE TABLE JOURNAL_ENTRIES;

-- Bornes plausibles et écart saisie / comptabilisation
SELECT MIN(posting_date), MAX(posting_date), MIN(amount), MAX(amount),
       COUNT_IF(entry_ts::DATE <> posting_date) AS saisies_decalees
FROM JOURNAL_ENTRIES;
-- 02 · Vérification de Cortex AI : modèle servi localement, routage inter-régions,
--      sortie structurée (response_format).

USE ROLE SYSADMIN;
USE WAREHOUSE AUDIT_WH;

-- 1. Modèle natif à Francfort
SELECT AI_COMPLETE('mistral-large2',
  'Réponds en un mot : quelle est la capitale de la France ?');

-- 2. Modèle servi depuis une autre région (teste le routage)
SELECT AI_COMPLETE('claude-haiku-4-5',
  'Réponds en un mot : quelle est la capitale de la France ?');

-- 3. Sortie structurée
SELECT AI_COMPLETE(
  model => 'claude-haiku-4-5',
  prompt => 'Libellé d''écriture : "Régul diverse". Compte : 6227 Frais d''actes et de contentieux. '
         || 'Classe le libellé en NORMAL, VAGUE ou INCOHERENT et justifie en une phrase.',
  model_parameters => {'temperature': 0},
  response_format => TYPE OBJECT(categorie STRING, justification STRING),
  show_details => TRUE
) AS verdict;
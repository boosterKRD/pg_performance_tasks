
CREATE EXTENSION IF NOT EXISTS pg_prewarm;
CREATE EXTENSION IF NOT EXISTS  pg_buffercache;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

DROP TABLE IF EXISTS payments;
DROP TABLE IF EXISTS payments_v2 CASCADE;


CREATE TABLE payments (
    id              	uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payer_id        	uuid NOT NULL,
    payee_id        	uuid NOT NULL,
    transaction_id  	uuid NOT NULL,
    status          	text NOT NULL,
    narrative       	text,
    payment_method  text,
    currency        	text,
    country_code   	text,
    amount          	integer NOT NULL,
    fee             		integer,
    retries         	integer DEFAULT 0,
    date            	timestamp without time zone NOT NULL DEFAULT now(),
    updated_at      	timestamp without time zone DEFAULT now(),
    notes           	text
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_status') THEN
    CREATE TYPE payment_status AS ENUM ('PENDING','COMPLETED','FAILED','CANCELED');
  END IF;
END$$;

-- ENUM for ‘status’ was added as a best practice (fewer pitfalls and reduced tiny storage space).
CREATE TABLE payments_v2 (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payer_id         uuid NOT NULL,
    payee_id         uuid NOT NULL,
    transaction_id   uuid NOT NULL,
    status           payment_status NOT NULL,
    narrative        text,
    payment_method   text,
    currency         text,
    country_code     text,
    amount           integer NOT NULL,
    fee              integer,
    retries          integer DEFAULT 0,
    date             timestamp without time zone NOT NULL DEFAULT now(),
    updated_at       timestamp without time zone DEFAULT now(),
    notes            text
);

CREATE TABLE payments_v3 (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payer_id         uuid NOT NULL,
    payee_id         uuid NOT NULL,
    transaction_id   uuid NOT NULL,
    status           payment_status NOT NULL,
    narrative        text,
    payment_method   text,
    currency         text,
    country_code     text,
    amount           integer NOT NULL,
    fee              integer,
    retries          integer DEFAULT 0,
    date             timestamp without time zone NOT NULL DEFAULT now(),
    updated_at       timestamp without time zone DEFAULT now(),
    notes            text
);

INSERT INTO payments (
  id, payer_id, payee_id, transaction_id, status, narrative, payment_method, currency, country_code,
  amount, fee, retries, date, updated_at, notes
)
SELECT
  gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
  (ARRAY['PENDING','COMPLETED','FAILED','CANCELED'])
    [1 + (CASE WHEN random() < 0.01 THEN 0 ELSE (random()*3)::int END)], -- 1% PENDING
  'payment ' || gs::text,
  (ARRAY['card','wallet','bank','cash'])[1+(random()*3)::int],
  (ARRAY['USD','EUR','GBP','RSD'])[1+(random()*3)::int],
  (ARRAY['US','GB','DE','RS','NL','CY'])[1+(random()*5)::int],
  CASE WHEN random() < 0.001 THEN 93087     -- ~0.1% точно 93087
       ELSE (10 + (random()*999990))::int
  END,
  (random()*500)::int,
  (random()*3)::int,
  now() - (random() * interval '365 days'),
  now() - (random() * interval '30 days'),
  NULL
FROM generate_series(1, COALESCE(current_setting('maratos.scale', true), '1000000')::int) AS gs;

INSERT INTO payments_v2 (
    id, payer_id, payee_id, transaction_id,
    status, narrative, payment_method, currency, country_code,
    amount, fee, retries, date, updated_at, notes
)
SELECT
    id, payer_id, payee_id, transaction_id,
    status::payment_status, narrative, payment_method, currency, country_code,
    amount, fee, retries, date, updated_at, notes
FROM payments;

INSERT INTO payments_v3 (
    id, payer_id, payee_id, transaction_id,
    status, narrative, payment_method, currency, country_code,
    amount, fee, retries, date, updated_at, notes
)
SELECT
    id, payer_id, payee_id, transaction_id,
    status::payment_status, narrative, payment_method, currency, country_code,
    amount, fee, retries, date, updated_at, notes
FROM payments;

CREATE INDEX payments_v2_pending_amount_idx ON payments_v2 (amount) WHERE status = 'PENDING';
CREATE INDEX payments_v3_pending_amount_idx ON payments_v3 (amount) INCLUDE (date, narrative) WHERE status = 'PENDING';

VACUUM ANALYZE payments;
VACUUM ANALYZE payments_v2;
VACUUM ANALYZE payments_v3;
BEGIN;

CREATE TABLE IF NOT EXISTS payroll.m_pay_matrix_levels (
    level_code varchar(20) PRIMARY KEY
);

-- Allow databases that ran the previous script to retain its old cell_no data.
ALTER TABLE payroll.m_pay_matrix_levels DROP CONSTRAINT IF EXISTS ck_pay_matrix_level_cell;
ALTER TABLE payroll.m_pay_matrix_levels DROP CONSTRAINT IF EXISTS ck_pay_matrix_level_code;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'payroll' AND table_name = 'm_pay_matrix_levels' AND column_name = 'cell_no') THEN
        ALTER TABLE payroll.m_pay_matrix_levels ALTER COLUMN cell_no DROP NOT NULL;
    END IF;
END;
$$;

INSERT INTO payroll.m_pay_matrix_levels (level_code)
SELECT DISTINCT upper(btrim(level_code)) FROM payroll.m_pay_matrix
WHERE NULLIF(btrim(level_code), '') IS NOT NULL
ON CONFLICT (level_code) DO NOTHING;

-- Serializes creation per level and rejects a stale next-cell selection.
-- The separate revision function continues to create versions of an existing cell.
CREATE OR REPLACE FUNCTION payroll.fn_add_next_pay_matrix(
    p_level text, p_cell integer, p_amount numeric, p_from date, p_to date DEFAULT NULL
) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_level text := upper(btrim(p_level));
    v_next bigint;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('pay_matrix_level'), hashtext(v_level));
    IF NOT EXISTS (SELECT 1 FROM payroll.m_pay_matrix_levels WHERE upper(btrim(level_code)) = v_level) THEN
        RAISE EXCEPTION 'Select a valid pay matrix level.';
    END IF;
    SELECT COALESCE(MAX(cell_no), 0)::bigint + 1 INTO v_next
    FROM payroll.m_pay_matrix WHERE upper(btrim(level_code)) = v_level;
    IF p_cell IS DISTINCT FROM v_next THEN
        RAISE EXCEPTION 'The next cell for % is %. Reload the form and try again.', v_level, v_next;
    END IF;
    RETURN payroll.fn_add_pay_matrix(v_level, p_cell, p_amount, p_from, p_to);
END;
$$;

COMMIT;

BEGIN;

CREATE OR REPLACE FUNCTION payroll.fn_get_pay_matrix()
RETURNS SETOF payroll.m_pay_matrix
LANGUAGE sql STABLE AS $$
    SELECT * FROM payroll.m_pay_matrix ORDER BY level_code, cell_no, effective_from DESC;
$$;

CREATE OR REPLACE FUNCTION payroll.fn_get_pay_matrix_by_id(p_id bigint)
RETURNS SETOF payroll.m_pay_matrix
LANGUAGE sql STABLE AS $$
    SELECT * FROM payroll.m_pay_matrix WHERE pay_matrix_id = p_id;
$$;

CREATE OR REPLACE FUNCTION payroll.fn_add_pay_matrix(
    p_level text, p_cell integer, p_amount numeric, p_from date, p_to date DEFAULT NULL
) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_id bigint;
BEGIN
    IF NULLIF(btrim(p_level), '') IS NULL OR p_cell IS NULL OR p_cell <= 0
       OR p_amount IS NULL OR p_amount <= 0 OR p_from IS NULL
       OR (p_to IS NOT NULL AND p_to < p_from) THEN
        RAISE EXCEPTION 'Enter a valid level, cell, amount and effective dates.';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('pay_matrix'), hashtext(upper(btrim(p_level)) || ':' || p_cell));
    IF EXISTS (SELECT 1 FROM payroll.m_pay_matrix m
               WHERE upper(btrim(m.level_code)) = upper(btrim(p_level)) AND m.cell_no = p_cell
                 AND m.effective_from <= COALESCE(p_to, 'infinity'::date)
                 AND p_from <= COALESCE(m.effective_to, 'infinity'::date)) THEN
        RAISE EXCEPTION 'The effective dates overlap another rate for this level and cell.';
    END IF;
    INSERT INTO payroll.m_pay_matrix(level_code, cell_no, sanctioned_amount, effective_from, effective_to)
    VALUES (upper(btrim(p_level)), p_cell, p_amount, p_from, p_to)
    RETURNING pay_matrix_id INTO v_id;
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION payroll.fn_revise_pay_matrix(p_id bigint, p_amount numeric, p_from date)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_old payroll.m_pay_matrix%ROWTYPE; v_new_id bigint;
BEGIN
    SELECT * INTO v_old FROM payroll.m_pay_matrix WHERE pay_matrix_id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pay matrix record not found.'; END IF;
    PERFORM pg_advisory_xact_lock(hashtext('pay_matrix'), hashtext(upper(btrim(v_old.level_code)) || ':' || v_old.cell_no));
    SELECT * INTO v_old FROM payroll.m_pay_matrix WHERE pay_matrix_id = p_id FOR UPDATE;
    IF p_amount IS NULL OR p_amount <= 0 OR p_from IS NULL OR p_from <= v_old.effective_from
       OR (v_old.effective_to IS NOT NULL AND p_from > v_old.effective_to) THEN
        RAISE EXCEPTION 'Enter a valid amount and a revision date within the existing rate period.';
    END IF;
    IF EXISTS (SELECT 1 FROM payroll.m_pay_matrix m WHERE upper(btrim(m.level_code)) = upper(btrim(v_old.level_code))
               AND m.cell_no = v_old.cell_no AND m.effective_from > v_old.effective_from) THEN
        RAISE EXCEPTION 'Only the latest rate for this level and cell can be revised.';
    END IF;
    UPDATE payroll.m_pay_matrix SET effective_to = p_from - 1 WHERE pay_matrix_id = p_id;
    v_new_id := payroll.fn_add_pay_matrix(v_old.level_code, v_old.cell_no, p_amount, p_from, v_old.effective_to);
    RETURN v_new_id;
END;
$$;

CREATE OR REPLACE FUNCTION payroll.fn_update_pay_matrix(
    p_id bigint, p_level text, p_cell integer, p_amount numeric, p_from date, p_to date DEFAULT NULL
) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_old payroll.m_pay_matrix%ROWTYPE;
BEGIN
    SELECT * INTO v_old FROM payroll.m_pay_matrix WHERE pay_matrix_id = p_id FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    IF EXISTS (SELECT 1 FROM employee.employee_master WHERE pay_matrix_id = p_id)
       OR EXISTS (SELECT 1 FROM payroll.t_employee_salary_headers WHERE pay_matrix_id = p_id) THEN
        RAISE EXCEPTION 'This rate is assigned to an employee or salary. Create a revision instead.';
    END IF;
    IF NULLIF(btrim(p_level), '') IS NULL OR p_cell IS NULL OR p_cell <= 0 OR p_amount IS NULL
       OR p_amount <= 0 OR p_from IS NULL OR (p_to IS NOT NULL AND p_to < p_from) THEN
        RAISE EXCEPTION 'Enter a valid level, cell, amount and effective dates.';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('pay_matrix'), hashtext(upper(btrim(p_level)) || ':' || p_cell));
    IF EXISTS (SELECT 1 FROM payroll.m_pay_matrix m WHERE m.pay_matrix_id <> p_id
               AND upper(btrim(m.level_code)) = upper(btrim(p_level)) AND m.cell_no = p_cell
               AND m.effective_from <= COALESCE(p_to, 'infinity'::date)
               AND p_from <= COALESCE(m.effective_to, 'infinity'::date)) THEN
        RAISE EXCEPTION 'The effective dates overlap another rate for this level and cell.';
    END IF;
    UPDATE payroll.m_pay_matrix SET level_code = upper(btrim(p_level)), cell_no = p_cell,
        sanctioned_amount = p_amount, effective_from = p_from, effective_to = p_to
    WHERE pay_matrix_id = p_id;
    RETURN true;
END;
$$;

COMMIT;



BEGIN;
CREATE SCHEMA IF NOT EXISTS attendance;

CREATE TABLE attendance.payroll_monthly_sheet (
  sheet_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  office_id bigint NOT NULL,
  pay_year integer NOT NULL CHECK (pay_year BETWEEN 1900 AND 9999),
  pay_month integer NOT NULL CHECK (pay_month BETWEEN 1 AND 12),
  total_days integer NOT NULL CHECK (total_days BETWEEN 28 AND 31),
  status varchar(10) NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'LOCKED')),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by varchar(100) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_by varchar(100) NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  locked_by varchar(100),
  locked_at timestamptz,
  CONSTRAINT payroll_monthly_sheet_period_unique UNIQUE (office_id, pay_year, pay_month),
  CONSTRAINT payroll_monthly_sheet_lock_check CHECK (
    (status = 'DRAFT' AND locked_by IS NULL AND locked_at IS NULL) OR
    (status = 'LOCKED' AND locked_by IS NOT NULL AND locked_at IS NOT NULL)
  ),
  CONSTRAINT payroll_monthly_sheet_days_check CHECK (
    total_days = EXTRACT(DAY FROM (make_date(pay_year, pay_month, 1) + interval '1 month - 1 day'))::integer
  )
);

CREATE TABLE attendance.payroll_monthly_entry (
  sheet_id bigint NOT NULL REFERENCES attendance.payroll_monthly_sheet(sheet_id),
  employee_id bigint NOT NULL REFERENCES employee.employee_master(employee_id),
  lop_days numeric NOT NULL DEFAULT 0 CHECK (lop_days >= 0 AND lop_days <= 31 AND mod(lop_days * 2, 1) = 0),
  PRIMARY KEY (sheet_id, employee_id)
);

-- Defend locked sheets even from accidental direct table edits.
CREATE FUNCTION attendance.fn_payroll_entry_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_sheet attendance.payroll_monthly_sheet%ROWTYPE; v_sheet_id bigint;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.sheet_id <> OLD.sheet_id THEN
    RAISE EXCEPTION 'Moving an attendance entry to another sheet is not permitted';
  END IF;
  IF TG_OP = 'DELETE' THEN v_sheet_id := OLD.sheet_id; ELSE v_sheet_id := NEW.sheet_id; END IF;
  SELECT * INTO v_sheet FROM attendance.payroll_monthly_sheet WHERE sheet_id = v_sheet_id FOR UPDATE;
  IF NOT FOUND OR v_sheet.status <> 'DRAFT' THEN RAISE EXCEPTION 'Attendance sheet is not editable'; END IF;
  IF TG_OP <> 'DELETE' AND NEW.lop_days > v_sheet.total_days THEN RAISE EXCEPTION 'LOP exceeds calendar days'; END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$;
CREATE TRIGGER payroll_entry_guard BEFORE INSERT OR UPDATE OR DELETE ON attendance.payroll_monthly_entry
FOR EACH ROW EXECUTE FUNCTION attendance.fn_payroll_entry_guard();

CREATE FUNCTION attendance.fn_payroll_sheet_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status = 'LOCKED' THEN RAISE EXCEPTION 'Locked attendance cannot be changed or deleted'; END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  IF (NEW.office_id, NEW.pay_year, NEW.pay_month, NEW.total_days) IS DISTINCT FROM
     (OLD.office_id, OLD.pay_year, OLD.pay_month, OLD.total_days) THEN
    RAISE EXCEPTION 'Attendance sheet office and period cannot be changed';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER payroll_sheet_guard BEFORE UPDATE OR DELETE ON attendance.payroll_monthly_sheet
FOR EACH ROW EXECUTE FUNCTION attendance.fn_payroll_sheet_guard();

-- Prepare one sheet with a backend-selected roster. 
CREATE FUNCTION attendance.fn_payroll_prepare(p_office_id bigint, p_year integer, p_month integer, p_actor text, p_employee_ids bigint[])
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_sheet_id bigint; v_days integer;
BEGIN
  IF p_office_id IS NULL OR p_office_id <= 0 OR p_actor IS NULL OR btrim(p_actor) = '' OR p_year NOT BETWEEN 1900 AND 9999 OR p_month NOT BETWEEN 1 AND 12 THEN RAISE EXCEPTION 'Invalid office, period or actor'; END IF;
  IF coalesce(cardinality(p_employee_ids), 0) = 0 OR array_position(p_employee_ids, NULL) IS NOT NULL OR
     (SELECT count(DISTINCT id) FROM unnest(p_employee_ids) AS t(id)) <> cardinality(p_employee_ids) THEN RAISE EXCEPTION 'Employee roster must contain unique IDs'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_employee_ids) AS t(id) LEFT JOIN employee.employee_master e ON e.employee_id = t.id
             WHERE e.employee_id IS NULL OR e.office_id IS DISTINCT FROM p_office_id) THEN RAISE EXCEPTION 'Employee not found in office'; END IF;
  v_days := EXTRACT(DAY FROM (make_date(p_year, p_month, 1) + interval '1 month - 1 day'))::integer;
  INSERT INTO attendance.payroll_monthly_sheet(office_id,pay_year,pay_month,total_days,created_by,updated_by)
    VALUES(p_office_id,p_year,p_month,v_days,p_actor,p_actor) RETURNING sheet_id INTO v_sheet_id;
  INSERT INTO attendance.payroll_monthly_entry(sheet_id,employee_id) SELECT v_sheet_id,id FROM unnest(p_employee_ids) AS t(id);
  RETURN v_sheet_id;
END $$;


-- Version prevents concurrent users from silently overwriting one another.
CREATE FUNCTION attendance.fn_payroll_save(p_sheet_id bigint, p_office_id bigint, p_actor text, p_version integer, p_entries jsonb)
RETURNS integer LANGUAGE plpgsql AS $$
DECLARE v_sheet attendance.payroll_monthly_sheet%ROWTYPE; v_count integer;
BEGIN
  IF p_actor IS NULL OR btrim(p_actor) = '' OR p_version IS NULL OR p_entries IS NULL OR jsonb_typeof(p_entries) <> 'array' THEN RAISE EXCEPTION 'Invalid save request'; END IF;
  SELECT * INTO v_sheet FROM attendance.payroll_monthly_sheet WHERE sheet_id = p_sheet_id AND office_id = p_office_id FOR UPDATE;
  IF NOT FOUND OR v_sheet.status <> 'DRAFT' THEN RAISE EXCEPTION 'Draft sheet not found'; END IF;
  IF v_sheet.version <> p_version THEN RAISE EXCEPTION 'Attendance version conflict' USING ERRCODE = '40001'; END IF;
  SELECT count(*) INTO v_count FROM attendance.payroll_monthly_entry WHERE sheet_id = p_sheet_id;
  IF jsonb_array_length(p_entries) <> v_count OR EXISTS (
    SELECT 1 FROM jsonb_to_recordset(p_entries) AS x("employeeId" bigint, "lopDays" numeric)
    WHERE x."employeeId" IS NULL OR x."lopDays" IS NULL OR x."lopDays" < 0 OR x."lopDays" > v_sheet.total_days OR mod(x."lopDays" * 2, 1) <> 0
       OR NOT EXISTS (SELECT 1 FROM attendance.payroll_monthly_entry e WHERE e.sheet_id = p_sheet_id AND e.employee_id = x."employeeId")
  ) OR (SELECT count(DISTINCT x."employeeId") FROM jsonb_to_recordset(p_entries) AS x("employeeId" bigint, "lopDays" numeric)) <> v_count THEN RAISE EXCEPTION 'Invalid or incomplete attendance entries'; END IF;
  UPDATE attendance.payroll_monthly_entry e SET lop_days = x."lopDays"
    FROM jsonb_to_recordset(p_entries) AS x("employeeId" bigint, "lopDays" numeric)
    WHERE e.sheet_id = p_sheet_id AND e.employee_id = x."employeeId";
  UPDATE attendance.payroll_monthly_sheet SET version = version + 1, updated_by = p_actor, updated_at = now() WHERE sheet_id = p_sheet_id RETURNING version INTO p_version;
  RETURN p_version;
END $$;

CREATE FUNCTION attendance.fn_payroll_lock(p_sheet_id bigint, p_office_id bigint, p_actor text, p_version integer)
RETURNS integer LANGUAGE plpgsql AS $$
DECLARE v_sheet attendance.payroll_monthly_sheet%ROWTYPE;
BEGIN
  IF p_actor IS NULL OR btrim(p_actor) = '' OR p_version IS NULL THEN RAISE EXCEPTION 'Invalid lock request'; END IF;
  SELECT * INTO v_sheet FROM attendance.payroll_monthly_sheet WHERE sheet_id = p_sheet_id AND office_id = p_office_id FOR UPDATE;
  IF NOT FOUND OR v_sheet.status <> 'DRAFT' THEN RAISE EXCEPTION 'Draft sheet not found'; END IF;
  IF v_sheet.version <> p_version THEN RAISE EXCEPTION 'Attendance version conflict' USING ERRCODE = '40001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM attendance.payroll_monthly_entry WHERE sheet_id = p_sheet_id) THEN RAISE EXCEPTION 'Cannot lock an empty sheet'; END IF;
  UPDATE attendance.payroll_monthly_sheet SET status = 'LOCKED', locked_by = p_actor, locked_at = now(), updated_by = p_actor, updated_at = now(), version = version + 1
    WHERE sheet_id = p_sheet_id RETURNING version INTO p_version;
  RETURN p_version;
END $$;
COMMIT;

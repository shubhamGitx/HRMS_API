BEGIN;

-- Menu 23 is the existing Payroll parent in the supplied database backup.
DO $$
DECLARE
    v_menu_id bigint;
    v_mapping_id integer;
BEGIN
    LOCK TABLE menu.menu_master IN SHARE ROW EXCLUSIVE MODE;
    LOCK TABLE menu.role_menu_mapping IN SHARE ROW EXCLUSIVE MODE;

    IF NOT EXISTS (SELECT 1 FROM menu.menu_master WHERE menu_id = 23 AND lang_code = 1 AND lower(menu_name) = 'payroll') THEN
        RAISE EXCEPTION 'Payroll menu 23 was not found. Check the parent menu before continuing.';
    END IF;

    SELECT menu_id INTO v_menu_id
    FROM menu.menu_master
    WHERE route_url = '/dashboard/payroll/pay-matrix' AND parent_id = 23
    ORDER BY menu_id LIMIT 1;

    IF v_menu_id IS NULL THEN
        SELECT COALESCE(MAX(menu_id), 0) + 1 INTO v_menu_id FROM menu.menu_master;
    END IF;

    INSERT INTO menu.menu_master(menu_id, menu_name, parent_id, route_url, icon_class, display_order, is_heading, is_active, lang_code)
    SELECT v_menu_id, names.menu_name, 23, '/dashboard/payroll/pay-matrix', 'bi-grid-3x3', 3, false, true, names.lang_code
    FROM (VALUES ('Pay Matrix', 1::smallint), ('वेतन मैट्रिक्स', 2::smallint)) AS names(menu_name, lang_code)
    WHERE NOT EXISTS (SELECT 1 FROM menu.menu_master m WHERE m.menu_id = v_menu_id AND m.lang_code = names.lang_code);

    IF NOT EXISTS (SELECT 1 FROM menu.role_menu_mapping WHERE user_role_id = 'DADM' AND menu_id = v_menu_id AND is_active) THEN
        UPDATE menu.role_menu_mapping SET is_active = true
        WHERE user_role_id = 'DADM' AND menu_id = v_menu_id;

        IF NOT FOUND THEN
            LOOP
                v_mapping_id := nextval('menu.role_menu_mapping_role_menu_mapping_id_seq');
                EXIT WHEN NOT EXISTS (SELECT 1 FROM menu.role_menu_mapping WHERE role_menu_mapping_id = v_mapping_id);
            END LOOP;
            INSERT INTO menu.role_menu_mapping(role_menu_mapping_id, user_role_id, menu_id, is_active)
            VALUES (v_mapping_id, 'DADM', v_menu_id, true);
        END IF;
    END IF;
END;
$$;

COMMIT;

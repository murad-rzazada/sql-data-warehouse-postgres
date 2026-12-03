-- crm_prd_info
-- Dublikat və ya NULL primary key
SELECT prd_id, COUNT(*) FROM silver.crm_prd_info
GROUP BY prd_id HAVING COUNT(*) > 1 OR prd_id IS NULL;

-- Artıq boşluqlar
SELECT prd_nm FROM silver.crm_prd_info WHERE prd_nm != TRIM(prd_nm);

-- Mənfi və ya NULL xərc
SELECT prd_cost FROM silver.crm_prd_info WHERE prd_cost < 0 OR prd_cost IS NULL;

-- Standartlaşdırılmış dəyərlər (nəticə: Mountain, Road, Other Sales, Touring, n/a)
SELECT DISTINCT prd_line FROM silver.crm_prd_info;

-- Son tarix başlanğıcdan əvvəl
SELECT * FROM silver.crm_prd_info WHERE prd_end_dt < prd_start_dt;

-- Üst-üstə düşən dövrlər (Baraa-da yoxdur: 3-cü qaydanı yoxlayır)
SELECT * FROM (
    SELECT prd_key, prd_start_dt, prd_end_dt,
           LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) AS next_start
    FROM silver.crm_prd_info
) t
WHERE prd_end_dt >= next_start;

-- Bir məhsulun birdən çox "cari" qeydi
SELECT prd_key, COUNT(*) FROM silver.crm_prd_info
WHERE prd_end_dt IS NULL
GROUP BY prd_key HAVING COUNT(*) > 1;
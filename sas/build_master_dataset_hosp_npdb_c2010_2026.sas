/*******************************************************************************
* PROGRAM:  build_master_dataset_hosp_npdb_2010_2026.sas
* PURPOSE:  Ingestion and integration of:
*             1) NPDB Physician Public Use Data File (explicit INFILE schema)
*             2) CMS Form 2552-10 Hospital Cost Reports (2010-2026 SAS files)
*             3) CMS IME/GME/DSH Reports (2010-2026 CSVs via explicit INFILE)
* OUTPUTS:  outlib.npdb_physician_clean        (Record-level NPDB, 2010-2026)
*           outlib.state_npdb_summary          (State x Year NPDB + 3-yr rolling)
*           outlib.hosp_cost_master            (Facility x Year, 2010-2026)
*           outlib.final_comparative_analysis  (Merged Facility x Year + State NPDB)
*******************************************************************************/

options compress=binary nomprint nosymbolgen dkrocond=nowarn dkricond=nowarn;

/*=============================================================================
  0. VERIFIED PATHS, LIBRARIES & LOOKUP FORMATS
=============================================================================*/
%let root_dir   = /home/u64303702/irmii data;
%let raw_cms    = &root_dir./Input Data;
%let raw_ime    = &root_dir./Input Data/CMS IME;
%let raw_npdb   = &root_dir./Input Data/NPDB_PHYSICIAN_ALLRPTS_2607.CSV;

libname cmsin  "&raw_cms." access=readonly;
libname outlib "&root_dir./Output Data" filelockwait=30;

/* Stop this submission if an NPDB input or intermediate step failed. */
%macro check_npdb_step(rc, step);
    %if &rc ne 0 and &rc ne 4 %then %do;
        %put ERROR: &step failed (return code &rc). See the preceding SAS log.;
        %abort cancel;
    %end;
%mend check_npdb_step;

%let npdb_detail_ready = 0;

/* CMS 2-digit SSA State Code -> 2-letter Postal Code fallback (from HCRIS_STATE_CODES.csv) */
proc format;
    value $ssa2st
        '01'='AL' '02'='AK' '03'='AZ' '04'='AR' '05','55','75'='CA'
        '06'='CO' '07'='CT' '08'='DE' '09'='DC' '10','68','69'='FL'
        '11'='GA' '12'='HI' '13'='ID' '14','78'='IL' '15'='IN'
        '16','76'='IA' '17','70'='KS' '18'='KY' '19','71'='LA' '20'='ME'
        '21','80'='MD' '22'='MA' '23'='MI' '24','77'='MN' '25'='MS'
        '26'='MO' '27'='MT' '28'='NE' '29'='NV' '30'='NH'
        '31'='NJ' '32'='NM' '33'='NY' '34'='NC' '35'='ND'
        '36','72'='OH' '37'='OK' '38'='OR' '39','73'='PA' '40'='PR'
        '41'='RI' '42'='SC' '43'='SD' '44'='TN' '45','67','74'='TX'
        '46'='UT' '47'='VT' '48'='VI' '49'='VA' '50'='WA'
        '51'='WV' '52'='WI' '53'='WY' '64'='AS' '65'='GU'
        other='  ';
run;

/* Annual CPI-U Lookup Table (U.S. City Average, All Items, 1982-84=100) */
data work.cpi_u;
    input year cpi_u;
    cpi_factor_2025 = 321.9 / cpi_u;
    datalines;
2010 218.056
2011 224.939
2012 229.594
2013 232.957
2014 236.736
2015 237.017
2016 240.007
2017 245.120
2018 251.107
2019 255.657
2020 258.811
2021 270.970
2022 292.655
2023 304.702
2024 313.689
2025 321.900
2026 321.900
;
run;
%check_npdb_step(&syserr, CPI lookup);


/*=============================================================================
  1. INGEST & CLEAN NPDB PHYSICIAN FILE (EXPLICIT SCHEMA - ZERO GUESSING ERRORS)
=============================================================================*/
data work.npdb_raw;
    infile "&raw_npdb." dsd dlm=',' missover firstobs=2 lrecl=32767;
    length
        SEQNO 8 RECTYPE $1 REPTYPE 8 ORIGYEAR 8
        WORKSTAT $2 WORKCTRY $10 HOMESTAT $2 HOMECTRY $10 LICNSTAT $2
        LICNFELD 8 PRACTAGE 8 GRAD 8
        ALGNNATR 8 ALEGATN1 8 ALEGATN2 8 OUTCOME 8
        MALYEAR1 8 MALYEAR2 8
        PAYMENT_STR $15 TOTALPMT_STR $15
        PAYNUMBR $1 NUMBPRSN 8 PAYTYPE $1 PYRRLTNS $2
        PTAGE 8 PTSEX $1 PTTYPE $1
        AAYEAR 8 AACLASS1 8 AACLASS2 8 AACLASS3 8 AACLASS4 8 AACLASS5 8
        BASISCD1 $2 BASISCD2 $2 BASISCD3 $2 BASISCD4 $2 BASISCD5 $2
        AALENTYP $1 AALENGTH 8 AAEFYEAR 8 AASIGYR 8
        TYPE 8 PRACTNUM 8
        ACCRRPTS 8 NPMALRPT 8 NPLICRPT 8 NPCLPRPT 8 NPPSMRPT 8
        NPDEARPT 8 NPEXCRPT 8 NPGARPT 8 NPCTMRPT 8 FUNDPYMT 8;

    input
        SEQNO RECTYPE $ REPTYPE ORIGYEAR
        WORKSTAT $ WORKCTRY $ HOMESTAT $ HOMECTRY $ LICNSTAT $
        LICNFELD PRACTAGE GRAD
        ALGNNATR ALEGATN1 ALEGATN2 OUTCOME
        MALYEAR1 MALYEAR2
        PAYMENT_STR $ TOTALPMT_STR $
        PAYNUMBR $ NUMBPRSN PAYTYPE $ PYRRLTNS $
        PTAGE PTSEX $ PTTYPE $
        AAYEAR AACLASS1 AACLASS2 AACLASS3 AACLASS4 AACLASS5
        BASISCD1 $ BASISCD2 $ BASISCD3 $ BASISCD4 $ BASISCD5 $
        AALENTYP $ AALENGTH AAEFYEAR AASIGYR
        TYPE PRACTNUM
        ACCRRPTS NPMALRPT NPLICRPT NPCLPRPT NPPSMRPT
        NPDEARPT NPEXCRPT NPGARPT NPCTMRPT FUNDPYMT;

    /* Clean dollar strings into exact numeric values */
    payment_num  = input(compress(PAYMENT_STR,  '$, '), ?? best32.);
    totalpmt_num = input(compress(TOTALPMT_STR, '$, '), ?? best32.);
run;
%check_npdb_step(&syserr, NPDB CSV import);

/* Step 1A: Practitioner-level adverse action history across ALL years (1990-2026) */
proc sql;
    create table work.npdb_pract_aa as
    select
        PRACTNUM,
        count(*) as pract_total_aa_rpts,
        max(case when REPTYPE in (301, 302) then 1 else 0 end) as pract_has_lic_aa,
        max(case when REPTYPE in (401, 402) then 1 else 0 end) as pract_has_clinpriv_aa,
        max(case when REPTYPE in (702, 703) then 1 else 0 end) as pract_has_excl_aa
    from work.npdb_raw
    where RECTYPE in ('A', 'C') and not missing(PRACTNUM)
    group by PRACTNUM;
quit;
%check_npdb_step(&sqlrc, Practitioner history);

/* Step 1B: Enrich & clean NPDB records for 2010-2026 */
proc sql;
    create table work.npdb_joined as
    select
        a.*,
        b.cpi_factor_2025,
        coalesce(c.pract_total_aa_rpts, 0)   as pract_total_aa_rpts,
        coalesce(c.pract_has_lic_aa, 0)      as pract_has_lic_aa,
        coalesce(c.pract_has_clinpriv_aa, 0) as pract_has_clinpriv_aa,
        coalesce(c.pract_has_excl_aa, 0)     as pract_has_excl_aa
    from work.npdb_raw as a
    left join work.cpi_u as b
        on a.ORIGYEAR = b.year
    left join work.npdb_pract_aa as c
        on a.PRACTNUM = c.PRACTNUM
    where a.ORIGYEAR between 2010 and 2026;
quit;
%check_npdb_step(&sqlrc, NPDB enrichment);

data work.npdb_physician_clean;
    set work.npdb_joined;
    length state $2 setting_clean $12 payer_clean $20 _pyr $2;

    /* State assignment per NPDB docs: WORKSTAT -> HOMESTAT -> LICNSTAT */
    state = upcase(strip(coalescec(WORKSTAT, HOMESTAT, LICNSTAT)));
    year  = ORIGYEAR;

    /* Primary severity: TOTALPMT when available, else PAYMENT; CPI-U adjusted */
    severity_nominal = coalesce(totalpmt_num, payment_num);
    if severity_nominal > 0 and not missing(cpi_factor_2025) then
        severity_real_2025 = severity_nominal * cpi_factor_2025;
    else severity_real_2025 = .;

    /* Record classification flags */
    is_malp_payment   = (RECTYPE in ('M', 'P') or REPTYPE in (101, 102));
    is_adverse_action = (RECTYPE in ('A', 'C'));

    /* Radiology & Diagnostic Error Tiers (checking BOTH ALEGATN1 and ALEGATN2) */
    is_rad_strict     = (is_malp_payment and (ALEGATN1 = 321 or ALEGATN2 = 321));
    is_rad_primary    = (is_malp_payment and ALEGATN1 = 321);
    is_diag_broad     = (is_malp_payment and (
                            ALEGATN1 in (101, 200, 323, 108, 310, 321) or
                            ALEGATN2 in (101, 200, 323, 108, 310, 321)));

    /* Outcome severity flags (OUTCOME is now properly numeric 1-10) */
    is_severe_outcome = (is_malp_payment and OUTCOME in (6, 7, 8, 9));
    is_death_outcome  = (is_malp_payment and OUTCOME = 9);

    /* Care setting (Inpatient vs Outpatient) */
    if      upcase(strip(PTTYPE)) = 'I' then setting_clean = 'Inpatient';
    else if upcase(strip(PTTYPE)) = 'O' then setting_clean = 'Outpatient';
    else if upcase(strip(PTTYPE)) = 'B' then setting_clean = 'Both';
    else                                     setting_clean = 'Unknown';

    /* Payer structure (PYRRLTNS is now properly character, scoped to malp payments) */
    is_state_pcf      = (is_malp_payment and FUNDPYMT = 1);
    is_primary_nonpcf = (is_malp_payment and (FUNDPYMT = 0 or missing(FUNDPYMT)));
    _pyr = upcase(strip(PYRRLTNS));
    if not is_malp_payment       then payer_clean = 'Not_Applicable';
    else if _pyr in ('P', '1')   then payer_clean = 'Primary_Commercial';
    else if _pyr in ('S', '3')   then payer_clean = 'Self_Insured';
    else if FUNDPYMT = 1 or _pyr in ('4', 'M', 'O') then payer_clean = 'State_PCF';
    else if _pyr = 'E'           then payer_clean = 'Excess_Insurer';
    else                              payer_clean = 'Other_Unknown';

    /* Reporting lag (guarding against erroneous MALYEAR1 values like 3999) */
    if 1970 <= MALYEAR1 <= ORIGYEAR then report_lag_yrs = ORIGYEAR - MALYEAR1;
    else report_lag_yrs = .;

    /* Repeat-claim & disciplinary risk flags */
    is_repeat_malp_md = (NPMALRPT > 1);
    has_linked_aa     = (pract_total_aa_rpts > 0);
    drop _pyr;
run;
%check_npdb_step(&syserr, Clean NPDB detail);
%let npdb_detail_ready = 1;

/* Make room for aggregation and retain the clean detail through the final save. */
proc datasets library=work nolist;
    delete npdb_raw npdb_pract_aa npdb_joined;
quit;

/* Step 1C: Build State x Year NPDB Summary + Exact Medians & 3-Year Rolling Totals */
proc sql;
    create table work.npdb_state_agg as
    select
        state,
        year,
        sum(is_malp_payment)                                                    as total_malp_claims,
        sum(case when is_primary_nonpcf then 1 else 0 end)                      as primary_nonpcf_claims,
        sum(case when is_state_pcf then 1 else 0 end)                           as state_pcf_claims,
        sum(case when is_malp_payment then severity_real_2025 else 0 end)       as total_malp_payout_2025,
        mean(case when is_malp_payment then severity_real_2025 else . end)      as mean_malp_payout_2025,
        mean(case when is_malp_payment then report_lag_yrs else . end)          as mean_malp_lag_yrs,

        /* Strict Radiology/Imaging Error (ALEGATN1=321 or ALEGATN2=321) */
        sum(is_rad_strict)                                                      as rad_claim_count,
        sum(is_rad_primary)                                                     as rad_primary_claim_count,
        sum(case when is_rad_strict and is_primary_nonpcf then 1 else 0 end)    as rad_nonpcf_claim_count,
        sum(case when is_rad_strict then severity_real_2025 else 0 end)         as rad_total_payout_2025,
        mean(case when is_rad_strict then severity_real_2025 else . end)        as mean_rad_payout_2025,
        mean(case when is_rad_strict then severity_nominal else . end)          as mean_rad_payout_nom,
        sum(case when is_rad_strict and setting_clean='Inpatient'  then 1 else 0 end) as rad_inpatient_claims,
        sum(case when is_rad_strict and setting_clean='Outpatient' then 1 else 0 end) as rad_outpatient_claims,
        sum(case when is_rad_strict and payer_clean='Self_Insured' then 1 else 0 end) as rad_selfinsured_claims,
        sum(case when is_rad_strict and is_severe_outcome then 1 else 0 end)    as rad_severe_claims,
        sum(case when is_rad_strict and is_death_outcome  then 1 else 0 end)    as rad_death_claims,
        sum(case when is_rad_strict and is_repeat_malp_md then 1 else 0 end)    as rad_repeat_md_claims,
        sum(case when is_rad_strict and has_linked_aa     then 1 else 0 end)    as rad_linked_aa_claims,

        /* Broad Diagnosis/Imaging Sensitivity Tier (101, 200, 323, 108, 310, 321) */
        sum(is_diag_broad)                                                      as diag_broad_claims,
        sum(case when is_diag_broad then severity_real_2025 else 0 end)         as diag_broad_payout_2025,
        mean(case when is_diag_broad then severity_real_2025 else . end)        as mean_diag_broad_payout_2025,

        /* Physician Adverse Actions */
        sum(is_adverse_action)                                                  as total_aa_reports
    from work.npdb_physician_clean
    where not missing(state)
    group by state, year;
quit;
%check_npdb_step(&sqlrc, State and year aggregation);

proc means data=work.npdb_physician_clean nway noprint;
    where is_malp_payment = 1 and not missing(state) and severity_real_2025 > 0;
    class state year;
    var severity_real_2025;
    output out=work.med_all(drop=_type_ _freq_)
        median=median_malp_payout_2025 p90=p90_malp_payout_2025;
run;
%check_npdb_step(&syserr, All-payment percentiles);

proc means data=work.npdb_physician_clean nway noprint;
    where is_rad_strict = 1 and not missing(state) and severity_real_2025 > 0;
    class state year;
    var severity_real_2025;
    output out=work.med_rad(drop=_type_ _freq_)
        median=median_rad_payout_2025 p90=p90_rad_payout_2025;
run;
%check_npdb_step(&syserr, Radiology percentiles);

proc means data=work.npdb_physician_clean nway noprint;
    where is_diag_broad = 1 and not missing(state) and severity_real_2025 > 0;
    class state year;
    var severity_real_2025;
    output out=work.med_diag(drop=_type_ _freq_)
        median=median_diag_broad_payout_2025;
run;
%check_npdb_step(&syserr, Diagnostic median);

proc sql;
    create table work.state_npdb_base as
    select
        a.*,
        b.median_malp_payout_2025,
        b.p90_malp_payout_2025,
        c.median_rad_payout_2025,
        c.p90_rad_payout_2025,
        d.median_diag_broad_payout_2025,
        case when a.total_malp_claims > 0 then a.rad_claim_count / a.total_malp_claims else . end as rad_share_of_malp,
        case when a.rad_claim_count > 0   then a.rad_death_claims / a.rad_claim_count  else . end as rad_death_rate,
        case when (a.rad_inpatient_claims + a.rad_outpatient_claims) > 0
             then a.rad_outpatient_claims / (a.rad_inpatient_claims + a.rad_outpatient_claims)
             else . end as rad_op_claim_share
    from work.npdb_state_agg as a
    left join work.med_all  as b on a.state = b.state and a.year = b.year
    left join work.med_rad  as c on a.state = c.state and a.year = c.year
    left join work.med_diag as d on a.state = d.state and a.year = d.year
    order by a.state, a.year;

    create table outlib.state_npdb_summary as
    select
        cur.*,
        (select sum(x.rad_claim_count)
         from work.state_npdb_base as x
         where x.state = cur.state and x.year between cur.year - 2 and cur.year) as rad_claims_3yr_sum,
        (select sum(x.rad_total_payout_2025)
         from work.state_npdb_base as x
         where x.state = cur.state and x.year between cur.year - 2 and cur.year) as rad_payout_3yr_sum_2025
    from work.state_npdb_base as cur
    order by cur.state, cur.year;
quit;
%check_npdb_step(&sqlrc, State NPDB summary);

proc datasets library=work nolist;
    delete npdb_state_agg med_all med_rad med_diag state_npdb_base;
quit;




/*=============================================================================
  2 & 3 (COMBINED): SINGLE-PASS YEARLY HASH JOIN, IN-YEAR DEDUP & ENGINEERING
=============================================================================*/
%macro build_hosp_master_opt(start_yr=2010, end_yr=2026);

    proc datasets library=outlib nolist;
        delete hosp_cost_master;
    quit;

    /* Suppress repetitive per-year notes so SAS Studio log never overflows
       (ERRORs and WARNINGs still print normally) */
    options nonotes;

    %do yr = &start_yr. %to &end_yr.;

        %if %sysfunc(exist(cmsin.prds_hosp10_yr&yr.)) %then %do;

            %let ime_file = &raw_ime./IME_GME&yr..CSV;
            %let has_ime  = %sysfunc(fileexist("&ime_file."));

            /* 2A. Fast explicit INFILE read of IME_GMEYYYY.CSV */
            %if &has_ime. %then %do;
                data work._ime_&yr.;
                    infile "&ime_file." dsd dlm=',' missover firstobs=2 lrecl=32767;
                    length
                        Provider_Number 8 ime_status $20 _fyb $12 _fye $12
                        _hname $60 _addr $60 _city $40 _pobox $30 ime_state $2
                        _zip $15 _cnty $40 ime_msa 8 rpt_rec_num 8 _fy 8
                        ime_part_a 8 ime_part_c 8 ime_capital_pps 8 total_ime_payments 8
                        dsh_part_a 8 dsh_part_c 8 total_dsh_payments 8
                        dgme_part_a_and_c 8 dgme_part_b 8 total_dgme_payments 8
                        ime_hospital_beds 8 ime_ld_beds 8 ime_total_hosp_beds 8
                        _mcare_days 8 _mcaid_days 8 _tot_days 8 _avail_days 8
                        ime_interns_residents 8 ime_payroll_ftes 8 _nonpaid 8
                        _chip_dis 8 ime_medicare_discharges 8 ime_medicaid_discharges 8
                        ime_total_discharges 8 _mhmo 8 _mhmo_ipf 8 _mhmo_irf 8
                        _m_ipf 8 _m_irf 8 _t_ipf 8 _t_irf 8;
                    input
                        Provider_Number ime_status $ _fyb $ _fye $
                        _hname $ _addr $ _city $ _pobox $ ime_state $
                        _zip $ _cnty $ ime_msa rpt_rec_num _fy
                        ime_part_a ime_part_c ime_capital_pps total_ime_payments
                        dsh_part_a dsh_part_c total_dsh_payments
                        dgme_part_a_and_c dgme_part_b total_dgme_payments
                        ime_hospital_beds ime_ld_beds ime_total_hosp_beds
                        _mcare_days _mcaid_days _tot_days _avail_days
                        ime_interns_residents ime_payroll_ftes _nonpaid
                        _chip_dis ime_medicare_discharges ime_medicaid_discharges
                        ime_total_discharges _mhmo _mhmo_ipf _mhmo_irf
                        _m_ipf _m_irf _t_ipf _t_irf;
                    keep rpt_rec_num ime_status ime_state ime_msa
                         ime_part_a ime_part_c ime_capital_pps total_ime_payments
                         dsh_part_a dsh_part_c total_dsh_payments
                         dgme_part_a_and_c dgme_part_b total_dgme_payments
                         ime_hospital_beds ime_ld_beds ime_total_hosp_beds
                         ime_interns_residents ime_payroll_ftes
                         ime_total_discharges ime_medicare_discharges ime_medicaid_discharges;
                run;
            %end;

            /* 2B. Single-pass CMS read + in-memory HASH join to IME (no PROC SQL copy!) */
            data work._yr_&yr.;
                /* Declare IME columns so HASH can populate them directly */
                length ime_status $20 ime_state $2
                       in_ime_gme_file ime_msa ime_part_a ime_part_c ime_capital_pps
                       total_ime_payments dsh_part_a dsh_part_c total_dsh_payments
                       dgme_part_a_and_c dgme_part_b total_dgme_payments
                       ime_hospital_beds ime_ld_beds ime_total_hosp_beds
                       ime_interns_residents ime_payroll_ftes
                       ime_total_discharges ime_medicare_discharges ime_medicaid_discharges 8;

                if _n_ = 1 then do;
                    %if &has_ime. %then %do;
                        declare hash h_ime(dataset:"work._ime_&yr.");
                        h_ime.defineKey('rpt_rec_num');
                        h_ime.defineData(
                            'ime_status','ime_state','ime_msa',
                            'ime_part_a','ime_part_c','ime_capital_pps','total_ime_payments',
                            'dsh_part_a','dsh_part_c','total_dsh_payments',
                            'dgme_part_a_and_c','dgme_part_b','total_dgme_payments',
                            'ime_hospital_beds','ime_ld_beds','ime_total_hosp_beds',
                            'ime_interns_residents','ime_payroll_ftes',
                            'ime_total_discharges','ime_medicare_discharges','ime_medicaid_discharges'
                        );
                        h_ime.defineDone();
                    %end;
                end;

                set cmsin.prds_hosp10_yr&yr.(
                    rename=(state=cms_ssa_state_cd)
                    drop=
                        _NAME_
                        /* Satellite / HHA / Subprovider noise */
                        H3_1_: H4_1_: H4_2_: S4_HHA: S5_:
                        D1_IPF_: D1_IRF_: D1_SNF_: D1_SUB:
                        D3_IPF_: D3_IRF_: D3_SNF_: D3_SUB:
                        D_2_IPF_: D_2_IRF_: D_2_SUB:
                        D_4_IPF_: D_4_IRF_: D_4_SNF_: D_4_SUB:
                        E2_SWSNF_: E3_1_: E3_2_: E3_3_: E3_4_: E3_5_: E3_6_:
                        E_B_IPF_: E_B_IRF_: E_B_SNF_: E_B_SUB:
                        D4_KIDNEY: D4_HEART: D4_LIVER: D4_LUNG:
                        D4_PANCREAS: D4_INTESTINE: D4_ISLET:
                        /* Ultra-sparse (>85% missing) Medicare pass-through grids */
                        D_1_HOS_: D_2_HOS_: D_3_HOS_: D_4_HOS_: S3_5_:
                        D_5_HOS_C3_: D_5_HOS_C4_: D_5_HOS_C5_: D_5_HOS_C6_: D_5_HOS_C7_:
                );

                /* Reset IME fields each row, then lookup via HASH */
                call missing(ime_status, ime_state, ime_msa,
                             ime_part_a, ime_part_c, ime_capital_pps, total_ime_payments,
                             dsh_part_a, dsh_part_c, total_dsh_payments,
                             dgme_part_a_and_c, dgme_part_b, total_dgme_payments,
                             ime_hospital_beds, ime_ld_beds, ime_total_hosp_beds,
                             ime_interns_residents, ime_payroll_ftes,
                             ime_total_discharges, ime_medicare_discharges, ime_medicaid_discharges);
                in_ime_gme_file = 0;
                %if &has_ime. %then %do;
                    if h_ime.find() = 0 then in_ime_gme_file = 1;
                %end;

                year         = &yr.;
                prvdr_num    = put(input(compress(prvdr_num), ?? best12.), z6.);
                rpt_stus_num = input(strip(rpt_stus_cd), ?? best8.);
                report_days  = ifn(not missing(fy_bgn_dt) and not missing(fy_end_dt),
                                   (fy_end_dt - fy_bgn_dt) + 1, .);
                if report_days >= 30 then annualize_factor = 365.25 / report_days;
                else annualize_factor = .;
            run;

            /* 2C. Sort & deduplicate JUST this year (~6,000 rows instead of 92,368!) */
            proc sort data=work._yr_&yr.;
                by prvdr_num descending report_days descending rpt_stus_num descending rpt_rec_num;
            run;

            data work._yr_clean_&yr.;
                set work._yr_&yr.;
                by prvdr_num;
                multi_rpt_flag = not (first.prvdr_num and last.prvdr_num);
                if not first.prvdr_num then delete;

                length state $2 hospital_name $80 city $40 zip_code $15 county $40 cbsa_code $10
                       fac_type $32 ownership_group $24 urban_rural $10
                       system_status $15 home_office_id $15 system_name $80;

                /*--- Demographics, Geography & System Affiliation ---*/
                state = upcase(strip(coalescec(
                            substr(strip(S2_1_C2_2), 1, 2),
                            ime_state,
                            put(strip(cms_ssa_state_cd), $ssa2st.)
                        )));
                hospital_name = strip(S2_1_C1_3);
                city          = strip(S2_1_C1_2);
                zip_code      = strip(S2_1_C3_2);
                county        = strip(S2_1_C4_2);
                cbsa_code     = strip(S2_1_C3_3);

                ccn_last4 = input(substr(prvdr_num, 3, 4), ?? best8.);
                if      1    <= ccn_last4 <= 879  then fac_type = 'Short-Term Acute (IPPS)';
                else if 1300 <= ccn_last4 <= 1399 then fac_type = 'Critical Access (CAH)';
                else if 2000 <= ccn_last4 <= 2299 then fac_type = 'Long-Term Care (LTCH)';
                else if 3025 <= ccn_last4 <= 3099 then fac_type = 'Rehabilitation (IRF)';
                else if 3300 <= ccn_last4 <= 3399 then fac_type = 'Childrens Hospital';
                else if 4000 <= ccn_last4 <= 4499 then fac_type = 'Psychiatric (IPF)';
                else                                   fac_type = 'Other';
                is_acute_or_cah = (fac_type in ('Short-Term Acute (IPPS)', 'Critical Access (CAH)'));

                ctrl_num = input(strip(S2_1_C1_21), ?? best8.);
                if      ctrl_num in (1, 2)       then ownership_group = 'Non-Profit';
                else if ctrl_num in (3, 4, 5, 6) then ownership_group = 'For-Profit';
                else if 7 <= ctrl_num <= 13      then ownership_group = 'Government';
                else                                  ownership_group = 'Unknown';

                geo_code = coalesce(S2_1_C1_26, S2_1_C1_27);
                if      geo_code = 1 then urban_rural = 'Urban';
                else if geo_code = 2 then urban_rural = 'Rural';
                else                      urban_rural = 'Unknown';

                home_office_id = strip(S2_1_C2_140);
                system_name    = strip(S2_1_C1_141);
                if upcase(strip(S2_1_C1_140)) = 'Y' or not missing(home_office_id) then do;
                    system_flag = 1; system_status = 'System';
                end;
                else if upcase(strip(S2_1_C1_140)) = 'N' then do;
                    system_flag = 0; system_status = 'Independent';
                end;
                else do;
                    system_flag = .; system_status = 'Unknown';
                end;

                /*--- Operations, Teaching & Core Finances ---*/
                total_beds           = coalesce(S3_1_C2_14, S3_1_C2_1, ime_total_hosp_beds);
                total_bed_days_avail = S3_1_C3_14;
                total_inpatient_days = S3_1_C8_14;
                medicare_days        = S3_1_C6_14;
                medicaid_days        = S3_1_C7_14;
                total_discharges     = coalesce(S3_1_C15_14, ime_total_discharges);
                medicare_discharges  = coalesce(S3_1_C13_14, ime_medicare_discharges);
                medicaid_discharges  = coalesce(S3_1_C14_14, ime_medicaid_discharges);
                total_payroll_ftes   = coalesce(S3_1_C10_14, ime_payroll_ftes);
                resident_ftes        = coalesce(S3_1_C9_14,  ime_interns_residents, 0);
                if total_bed_days_avail > 0 then occupancy_rate = total_inpatient_days / total_bed_days_avail;
                else occupancy_rate = .;

                ime_payment_total    = coalesce(total_ime_payments, sum(E_A_HOS_C1_29, E_A_HOS_C1_2901), 0);
                dsh_payment_total    = coalesce(total_dsh_payments, E_A_HOS_C1_34, 0);
                is_teaching_hosp     = (resident_ftes > 0 or ime_payment_total > 0);

                gross_patient_rev    = G3_C1_1;
                contractual_allow    = G3_C1_2;
                net_patient_rev      = G3_C1_3;
                total_operating_exp  = coalesce(G3_C1_4, G2_C2_43);
                operating_income     = G3_C1_5;
                net_income           = G3_C1_29;
                if net_patient_rev > 0 then operating_margin = operating_income / net_patient_rev;
                else operating_margin = .;
                if net_patient_rev > 0 then total_margin = net_income / net_patient_rev;
                else total_margin = .;

                net_ag_cost          = B_1_C0_5;
                if total_operating_exp > 0 then ag_share_of_opex = net_ag_cost / total_operating_exp;
                else ag_share_of_opex = .;

                gross_fixed_assets_tiv = sum(0,
                    max(G_C1THRU4_12, 0), max(G_C1THRU4_13, 0), max(G_C1THRU4_15, 0),
                    max(G_C1THRU4_17, 0), max(G_C1THRU4_19, 0), max(G_C1THRU4_21, 0),
                    max(G_C1THRU4_23, 0), max(G_C1THRU4_25, 0));
                total_assets         = G_C1THRU4_36;
                total_liabilities    = G_C1THRU4_51;
                total_fund_balance   = G_C1THRU4_59;

                cost_to_charge_s10   = coalesce(S10_1_C1_1,  S10_C1_1);
                uncomp_care_cost     = coalesce(S10_1_C1_30, S10_C1_30);
                charity_care_cost    = coalesce(S10_1_C1_23, S10_C1_23);

                /*--- Full Radiology & Imaging Suite (Lines 54 - 58) ---*/
                rad_diag_cost       = max(B_1_C26_54, 0);
                rad_ther_cost       = max(B_1_C26_55, 0);
                rad_nucmed_cost     = max(B_1_C26_56, 0);
                rad_ct_cost         = max(B_1_C26_57, 0);
                rad_mri_cost        = max(B_1_C26_58, 0);
                rad_total_cost      = sum(0, rad_diag_cost, rad_ther_cost, rad_nucmed_cost, rad_ct_cost, rad_mri_cost);
                rad_adv_img_cost    = sum(0, rad_ct_cost, rad_mri_cost, rad_nucmed_cost);

                rad_direct_salaries = sum(0, max(A_C1_54,0), max(A_C1_55,0), max(A_C1_56,0), max(A_C1_57,0), max(A_C1_58,0));
                rad_direct_other    = sum(0, max(A_C2_54,0), max(A_C2_55,0), max(A_C2_56,0), max(A_C2_57,0), max(A_C2_58,0));
                rad_capital_cost    = sum(0, max(B_2_C26_54,0), max(B_2_C26_55,0), max(B_2_C26_56,0), max(B_2_C26_57,0), max(B_2_C26_58,0));

                rad_resident_cost   = sum(0,
                    max(B_1_C21_54,0), max(B_1_C21_55,0), max(B_1_C21_56,0), max(B_1_C21_57,0), max(B_1_C21_58,0),
                    max(B_1_C22_54,0), max(B_1_C22_55,0), max(B_1_C22_56,0), max(B_1_C22_57,0), max(B_1_C22_58,0));
                has_rad_residency   = (rad_resident_cost > 0);

                rad_ip_charges      = sum(0, max(C_1_C6_54,0), max(C_1_C6_55,0), max(C_1_C6_56,0), max(C_1_C6_57,0), max(C_1_C6_58,0));
                rad_op_charges      = sum(0, max(C_1_C7_54,0), max(C_1_C7_55,0), max(C_1_C7_56,0), max(C_1_C7_57,0), max(C_1_C7_58,0));
                rad_total_charges   = sum(0, rad_ip_charges, rad_op_charges);
                rad_ct_mri_charges  = sum(0, max(C_1_C6_57,0), max(C_1_C7_57,0), max(C_1_C6_58,0), max(C_1_C7_58,0));

                rad_medicare_ip_chg = sum(0, max(D3_HOS_C2_54,0), max(D3_HOS_C2_55,0), max(D3_HOS_C2_56,0), max(D3_HOS_C2_57,0), max(D3_HOS_C2_58,0));
                rad_medicare_op_chg = sum(0, max(D_5_HOS_C2_54,0), max(D_5_HOS_C2_55,0), max(D_5_HOS_C2_56,0), max(D_5_HOS_C2_57,0), max(D_5_HOS_C2_58,0));

                has_any_radiology   = (rad_total_cost > 0 or rad_total_charges > 0);
                if total_operating_exp > 0 then rad_cost_share_opex = rad_total_cost / total_operating_exp;
                else rad_cost_share_opex = .;
                if gross_patient_rev > 0 then rad_chg_share_rev = rad_total_charges / gross_patient_rev;
                else rad_chg_share_rev = .;
                if rad_total_charges > 0 then rad_op_charge_share = rad_op_charges / rad_total_charges;
                else rad_op_charge_share = .;
                if rad_total_charges > 0 then rad_ct_mri_share = rad_ct_mri_charges / rad_total_charges;
                else rad_ct_mri_share = .;
                if rad_total_charges > 0 then rad_implied_rcc = rad_total_cost / rad_total_charges;
                else rad_implied_rcc = .;
                if total_beds > 0 then rad_cost_per_bed = rad_total_cost / total_beds;
                else rad_cost_per_bed = .;
            run;

            /* Append directly into permanent master (already deduped & compressed!) */
            proc append base=outlib.hosp_cost_master data=work._yr_clean_&yr. force;
            run;

            proc datasets library=work nolist;
                delete _ime_&yr. _yr_&yr. _yr_clean_&yr.;
            quit;

        %end;
    %end;

    options notes;
%mend build_hosp_master_opt;

%build_hosp_master_opt(start_yr=2010, end_yr=2026);


/*=============================================================================
  4. ZERO-DUPLICATION MERGE: SAVE STATE EXPOSURE + CREATE SQL VIEW
     (Uses ~0 MB extra disk space & runs in <1 second; query it like any table!)
=============================================================================*/
proc sql;
    create table outlib.state_hosp_exposure as
    select
        state,
        year,
        count(*)                    as state_n_hospitals,
        sum(is_acute_or_cah)        as state_n_acute_cah,
        sum(total_beds)             as state_total_beds,
        sum(total_operating_exp)    as state_total_opex,
        sum(gross_fixed_assets_tiv) as state_total_tiv,
        sum(rad_total_cost)         as state_rad_total_cost,
        sum(rad_total_charges)      as state_rad_total_charges,
        sum(rad_ip_charges)         as state_rad_ip_charges,
        sum(rad_op_charges)         as state_rad_op_charges
    from outlib.hosp_cost_master
    where not missing(state)
    group by state, year;

    /* Logical VIEW joining the wide hospital master + state exposure + NPDB summary */
    create view outlib.final_comparative_analysis as
    select
        h.*,
        e.state_n_hospitals, e.state_n_acute_cah, e.state_total_beds,
        e.state_rad_total_cost, e.state_rad_total_charges,

        n.total_malp_claims, n.primary_nonpcf_claims, n.state_pcf_claims,
        n.total_malp_payout_2025, n.mean_malp_payout_2025, n.median_malp_payout_2025,
        n.p90_malp_payout_2025, n.mean_malp_lag_yrs,

        n.rad_claim_count, n.rad_primary_claim_count, n.rad_nonpcf_claim_count,
        n.rad_total_payout_2025, n.mean_rad_payout_2025, n.median_rad_payout_2025,
        n.p90_rad_payout_2025, n.rad_inpatient_claims, n.rad_outpatient_claims,
        n.rad_op_claim_share, n.rad_selfinsured_claims, n.rad_severe_claims,
        n.rad_death_claims, n.rad_death_rate, n.rad_repeat_md_claims,
        n.rad_linked_aa_claims, n.rad_share_of_malp,
        n.rad_claims_3yr_sum, n.rad_payout_3yr_sum_2025,

        n.diag_broad_claims, n.diag_broad_payout_2025,
        n.mean_diag_broad_payout_2025, n.median_diag_broad_payout_2025,
        n.total_aa_reports,

        case when e.state_rad_total_charges > 0
             then (n.rad_claim_count / (e.state_rad_total_charges / 1e8)) else . end as state_rad_claims_per_100m_chg,
        case when e.state_rad_total_cost > 0
             then (n.rad_total_payout_2025 / (e.state_rad_total_cost / 1e6)) else . end as state_rad_loss_per_1m_radcost,
        case when e.state_total_tiv > 0
             then (n.total_malp_payout_2025 / (e.state_total_tiv / 1e6)) else . end as state_malp_loss_per_1m_tiv,
        case when e.state_total_beds > 0
             then (n.total_malp_claims / (e.state_total_beds / 1000)) else . end as state_malp_claims_per_1k_beds
    from outlib.hosp_cost_master as h
    left join outlib.state_hosp_exposure as e
        on h.state = e.state and h.year = e.year
    left join outlib.state_npdb_summary as n
        on h.state = n.state and h.year = n.year;
quit;


/*=============================================================================
  5. QUICK QA DIAGNOSTICS
=============================================================================*/
title "QA 1: Verify NPDB Payer Clean & Non-Zero TOTALPMT Recovery";
proc freq data=work.npdb_physician_clean;
    where is_rad_strict = 1;
    tables payer_clean setting_clean OUTCOME / missing;
run;

title "QA 2: Verify Hospital-to-NPDB State Merge Match Rate by Year";
proc means data=outlib.final_comparative_analysis n nmiss mean median maxdec=2;
    class year;
    var has_any_radiology rad_total_cost rad_cost_share_opex
        total_malp_claims rad_claim_count median_rad_payout_2025;
run;

title "QA 3: Final Master Breakdown by Facility Type, System Status & Urban/Rural";
proc freq data=outlib.final_comparative_analysis;
    tables fac_type system_status urban_rural ownership_group / missing;
run;
title;

/* Save the record-level output after all reports have used the current WORK copy.
   If the destination was locked, close the table or release the owning SAS job,
   then submit %publish_npdb_detail; again within this same SAS session. */
%macro publish_npdb_detail;
    %local save_rc;
    %if &npdb_detail_ready ne 1 or
        %sysfunc(exist(work.npdb_physician_clean)) = 0 %then %do;
        %put ERROR: Rebuild the NPDB detail in this session before saving it.;
        %return;
    %end;

    data outlib.npdb_physician_clean;
        set work.npdb_physician_clean;
    run;
    %let save_rc = &syserr;
    %if &save_rc = 0 %then %do;
        %put NOTE: Published OUTLIB.NPDB_PHYSICIAN_CLEAN from this run.;
    %end;
    %else %do;
        %put WARNING: Check the preceding log for the final NPDB save (SYSERR=&save_rc).;
        %put WARNING: WORK.NPDB_PHYSICIAN_CLEAN is available in this session for retry.;
    %end;
%mend publish_npdb_detail;

%publish_npdb_detail;

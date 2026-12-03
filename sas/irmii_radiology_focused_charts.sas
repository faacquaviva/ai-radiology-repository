/* Focused research charts for radiology AI liability and insurance.
   Run after the master build. Output is four decision-oriented pages.
   Strict/broad cohorts overlap. NPDB counts are payment reports, not clinical error rates.
   CMS premium fields are hospital-wide. State-year claims cannot be linked to a hospital.
   Scenario assumptions below are editable and must be validated with pilot data. */

%let project_dir=/home/u64303702/irmii data;
%let input_dir=&project_dir/Output Data;
%let output_dir=&project_dir/Output;
%let detail_member=npdb_physician_clean;
%let first_year=2011;
%let last_year=2025;

/* AI scenario assumptions, per 100,000 eligible scans */
%let baseline_rate=0.5;        /* paid imaging reports per 100,000 scans */
%let addressable_share=0.60;   /* share plausibly addressable by the tool */
%let buyer_retained_share=0.40;/* share of loss ultimately borne by buyer */
libname src "&input_dir" access=readonly;

%macro require(member);
 %if not %sysfunc(exist(src.&member)) %then %do;
  %put ERROR: Missing SRC.&member. Check INPUT_DIR.;
  %abort cancel;
 %end;
%mend;
%require(&detail_member)
%require(hosp_cost_master)

data _null_;
 if not fileexist("&output_dir") then do;
  length folder $512;
  folder=dcreate('Output',"&project_dir");
  if missing(folder) and not fileexist("&output_dir") then abort cancel;
 end;
run;

/* CPI factors reproduce the build's 2025-dollar adjustment. */
data work.cpi;
 input year cpi;
 factor=321.9/cpi;
 datalines;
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
;
run;

/* Keep every payment report and tag overlapping broad and strict cohorts. */
data work.claims;
 set src.&detail_member(keep=year is_malp_payment is_rad_strict is_diag_broad
                           severity_real_2025 totalpmt_num payment_num);
 where &first_year<=year<=&last_year and is_malp_payment=1;
 length cohort $20;
 cohort='All malpractice'; output;
 if is_diag_broad then do; cohort='Broad diagnostic'; output; end;
 if is_rad_strict then do; cohort='Strict imaging'; output; end;
run;
proc sql;
 create table work.claim_trend as
 select year, cohort, count(*) as paid_reports
 from work.claims group by year,cohort order by cohort,year;
 create table work.severity as
 select year,cohort,severity_real_2025 as payout
 from work.claims where severity_real_2025>0;
quit;
proc means data=work.severity nway noprint;
 class year cohort;
 var payout;
 output out=work.severity_trend(drop=_type_ _freq_)
 median=median_pay p90=p90_pay;
run;

/* Index total dollars to the first year. This removes inflation, not changes in
   number/composition of hospitals or NPDB reports. */
data work.cms;
 set src.hosp_cost_master(keep=year rad_total_cost S2_1_C1_11801);
 where &first_year<=year<=&last_year;
 prem=S2_1_C1_11801;
 if rad_total_cost>=0 then rad_real=rad_total_cost;
 if prem>=0 then prem_real=prem;
run;
proc sql;
 create table work.cms_annual as
 select year,sum(rad_real) as radiology_cost,
        sum(prem_real) as malpractice_premium
 from work.cms group by year;
 create table work.npdb_annual as
 select year,
  sum(severity_real_2025) as all_payout,
  sum(case when is_diag_broad then severity_real_2025 else 0 end) as broad_payout,
  sum(case when is_rad_strict then severity_real_2025 else 0 end) as strict_payout
 from src.&detail_member
 where &first_year<=year<=&last_year and is_malp_payment=1
 group by year;
 create table work.index_raw as
 select c.year,c.radiology_cost,c.malpractice_premium,
        n.all_payout,n.broad_payout,n.strict_payout
 from work.cms_annual as c left join work.npdb_annual as n on c.year=n.year
 order by c.year;
quit;
data work.indexed;
 merge work.index_raw work.cpi;
 by year;
 /* NPDB payouts were already converted to 2025 dollars by the build. */
 radiology_cost=radiology_cost*factor;
 malpractice_premium=malpractice_premium*factor;
 array real_amount[5] radiology_cost malpractice_premium all_payout broad_payout strict_payout;
 array idx[5] rad_idx premium_idx all_idx broad_idx strict_idx;
 array base[5] _temporary_;
 do i=1 to dim(real_amount);
  if year=&first_year then base[i]=real_amount[i];
  if base[i]>0 then idx[i]=100*real_amount[i]/base[i];
 end;
 drop i;
run;

/* Sensitivity only: retained expected losses per 100,000 scans, not error rate.
   Use historical strict-imaging mean payment and an assumed claims/scan baseline. */
proc sql noprint;
 select mean(payout) into :strict_mean trimmed
 from work.severity where cohort='Strict imaging';
quit;
data work.scenario;
 do frequency_reduction=0 to 0.6 by 0.1;
  do severity_change=-0.2 to 0.5 by 0.1;
   baseline_losses=&baseline_rate*&addressable_share*&strict_mean*&buyer_retained_share;
   expected_savings=baseline_losses*
      (1-(1-frequency_reduction)*(1+severity_change));
   output;
  end;
 end;
run;

options orientation=landscape;
ods pdf file="&output_dir/irmii_focused_research_charts.pdf" style=pearl;
ods graphics on / reset=all width=9in height=5.4in;

/* 1. Scale and direction of paid-report trends, with overlap explicit. */
title 'Paid malpractice reports by allegation scope, 2011–2025';
footnote 'Counts are reports, not incidence rates. Broad includes strict imaging. Groups overlap. No scan denominator is available.';
proc sgplot data=work.claim_trend;
 series x=year y=paid_reports / group=cohort markers;
 xaxis values=(&first_year to &last_year by 1) integer label='NPDB report year';
 yaxis grid type=log label='Paid malpractice reports (log scale)';
run;

/* 2. Severity and tail risk: median and 90th percentile, in 2025 dollars. */
title 'Payment severity and upper tail by allegation scope';
footnote 'Positive recorded payments only. A long right tail matters to insurance limits. Broad and strict groups overlap.';
proc sgpanel data=work.severity_trend;
 panelby cohort / columns=3;
 series x=year y=median_pay / legendlabel='Median payment';
 series x=year y=p90_pay / legendlabel='90th percentile';
 colaxis values=(&first_year to &last_year by 1) integer label='Year';
 rowaxis grid valuesformat=dollar12. label='Payment (2025 dollars)';
run;

/* 3. Compare inflation-adjusted market totals. Series indexed to 2011=100.
   Premium is hospital-wide; NPDB amounts and CMS totals have different universes. */
title 'How hospital radiology spending and liability payments changed';
footnote 'Inflation-adjusted totals indexed to 2011=100. Premiums are hospital-wide. Different reporting populations; trends are contextual, not causal.';
proc sgplot data=work.indexed;
 series x=year y=rad_idx / markers legendlabel='Hospital radiology costs';
 series x=year y=premium_idx / markers legendlabel='Hospital malpractice premiums';
 series x=year y=all_idx / markers legendlabel='All NPDB payouts';
 series x=year y=broad_idx / markers legendlabel='Broad diagnostic payouts';
 series x=year y=strict_idx / markers legendlabel='Strict imaging payouts';
 xaxis values=(&first_year to &last_year by 1) integer label='Year';
 yaxis grid label='Index (2011=100)';
run;

/* 4. Break-even frontier: dollars of buyer-retained claim savings per
   100,000 scans. Workflow savings and vendor/insurer prices are excluded. */
title 'What frequency and severity improvement would create retained-loss savings?';
footnote "Illustrative inputs per 100,000 scans: paid-report rate=&baseline_rate, addressable share=&addressable_share, buyer-retained loss share=&buyer_retained_share. Replace with pilot/contract evidence.";
proc sgplot data=work.scenario;
 heatmapparm x=frequency_reduction y=severity_change colorresponse=expected_savings /
   colormodel=(CX9B382F CXF0E7D5 CX247C6A);
 format frequency_reduction severity_change percent8.0 expected_savings dollar12.;
 xaxis values=(0 to 0.6 by 0.1) label='Reduction in paid-report frequency on addressable cases';
 yaxis values=(-0.2 to 0.5 by 0.1) label='Change in average payment severity';
run;

title; footnote; ods pdf close;
libname src clear;

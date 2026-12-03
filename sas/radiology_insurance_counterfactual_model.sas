/*******************************************************************************
* PROGRAM:  radiology_insurance_counterfactual_model.sas
* PURPOSE:  Estimate the historical malpractice baseline and visualize what would
have to be true for a radiology AI product to be profitable.
* OUTPUTS:  outlib.irmii_ai_insurance_model.pdf
*******************************************************************************/

/* Run after the hospital/NPDB build. Monetary scenario inputs are annual 2025 USD.
   Change detail_member to the timestamped member printed by the build if needed. */
%let root=/home/u64303702/irmii data;
%let detail_member=npdb_physician_clean;
libname src "&root/Output Data" access=readonly;

/* Hypothetical buyer inputs. Replace with exposure, time studies and contract terms.
   Frequency is paid reports per 100,000 eligible scans, not clinical error frequency.
   Use distinct surplus shares for preventing a loss and transferring a retained loss. */
%let scans=50000;
%let reports_per_100k=0.5;
%let addressable=0.60;
%let retained=0.40;
%let workflow_per_scan=1;
%let oversight=15000;
%let developer_cost=20000;
%let developer_margin=0.20;
%let insurance_expenses=2000;
%let insurer_margin=0.15;
%let trigger_probability=0.70;
%let deductible=10000;
%let limit=250000;

%macro required(member);
%if not %sysfunc(exist(src.&member)) %then %do;
 %put ERROR: Missing SRC.&member.. Check input folder and DETAIL_MEMBER.;
 %abort cancel;
%end;
%mend;
%required(&detail_member)
%required(hosp_cost_master)
data _null_;
 if not fileexist("&root/Output") then do;
   length folder $512;
   folder=dcreate('Output',"&root");
   if missing(folder) then abort cancel;
 end;
run;

data work.ai_reports;
 set src.&detail_member(keep=year is_malp_payment is_rad_strict is_diag_broad severity_real_2025);
 where year between 2011 and 2025 and is_malp_payment=1;
 length cohort $18;
 cohort='All malpractice'; output;
 if is_diag_broad then do; cohort='Broad diagnostic'; output; end;
 if is_rad_strict then do; cohort='Strict imaging'; output; end;
run;
proc summary data=work.ai_reports nway;
 class year cohort;
 var severity_real_2025;
 output out=work.ai_annual(drop=_type_ rename=(_freq_=reports))
 n=valued median=median_pay p90=p90_pay mean=mean_pay;
run;
proc sql;
 create table work.ai_severity as select severity_real_2025 as amount
 from work.ai_reports where cohort='Strict imaging' and severity_real_2025>0;
 select mean(amount),count(*) into :avgpay trimmed,:npaid trimmed from work.ai_severity;
quit;
%macro checkseverity;
 %if &npaid=0 %then %do;
 %put ERROR: No positive strict imaging payments for 2011-2025.;
 %abort cancel;
 %end;
%mend;
%checkseverity
proc sort data=work.ai_severity out=work.ai_sorted; by descending amount; run;
data work.ai_tail;
 set work.ai_sorted end=last;
 total+amount;
 if _n_<=ceil(&npaid/10) then largest+amount;
 if last then do; top_share=largest/total; output; end;
 keep total largest top_share;
run;

/* Contemporary hospital comparison only. Medians use available values separately. */
proc summary data=src.hosp_cost_master nway;
 where year=2025;
 var rad_total_cost S2_1_C1_11801;
 output out=work.ai_cms(drop=_type_ rename=(_freq_=hospitals))
 n=cost_n prem_n median=median_rad_cost median_premium;
run;

data work.ai_grid;
 do frequency_reduction=-0.2 to 0.6 by 0.1;
   do severity_change=-0.3 to 0.5 by 0.1;
     baseline=&scans*&reports_per_100k/100000*&avgpay;
     avoided=baseline*&addressable*(1-(1-frequency_reduction)*(1+severity_change));
     ceiling=&retained*avoided+&scans*&workflow_per_scan-&oversight;
     output;
   end;
 end;
run;

/* Policy pays only from the buyer's assumed retained portion of a triggered claim.
   Untriggered losses remain with existing payers. No premium-credit assumption.
   Integrate the nonlinear deductible and limit over actual payment sizes.
   All configurations below are hypothetical; replace effects with pilot evidence. */
data work.ai_modes;
 length mode $12;
 input mode $ reduction severity_change;
 datalines;
Assistive 0.20 0
Autonomous 0.30 0.10
;
run;
proc sql;
 create table work.ai_layers as select mode,reduction,severity_change,
 mean(min(&limit,max(0,&retained*amount*(1+severity_change)-&deductible))) as layer
 from work.ai_modes,work.ai_severity group by mode,reduction,severity_change;
quit;
data work.ai_prices work.ai_sensitivity;
 set work.ai_layers;
 length scenario $32 driver $26;
 do bundled=0 to 1;
 do test=0 to 12;
    volume=&scans; freq=&reports_per_100k; scope=&addressable;
    benefit=&workflow_per_scan; review=&oversight; effect=reduction;
    if test=0 then driver='Base';
    else do;
      multiplier=ifn(mod(test,2)=1,0.5,1.5);
      select(ceil(test/2));
        when(1) do; driver='Scan volume'; volume=volume*multiplier; end;
        when(2) do; driver='Paid-report rate'; freq=freq*multiplier; end;
        when(3) do; driver='Addressable fraction'; scope=min(1,scope*multiplier); end;
        when(4) do; driver='Workflow value per scan'; benefit=benefit*multiplier; end;
        when(5) do; driver='Oversight cost'; review=review*multiplier; end;
        when(6) do; driver='Frequency reduction'; effect=min(1,effect*multiplier); end;
        otherwise;
      end;
    end;
    exposed=volume*freq/100000*scope;
    avoided=exposed*&avgpay*(1-(1-effect)*(1+severity_change));
    indemnity=bundled*exposed*(1-effect)*&trigger_probability*layer;
    buyer_max=&retained*avoided+volume*benefit-review+indemnity;
    developer_min=&developer_cost/(1-&developer_margin);
    insurer_min=bundled*(indemnity+&insurance_expenses)/(1-&insurer_margin);
    floor=developer_min+insurer_min;
    room=buyer_max-floor;
    scenario=catx(' ',mode,ifc(bundled,'+ policy','alone'));
    if test=0 then output work.ai_prices;
    else if mode='Assistive' and bundled then output work.ai_sensitivity;
 end;
 end;
run;
proc sql;
 create table work.ai_ranges as select driver,min(room) as low,max(room) as high,
 max(room)-min(room) as span from work.ai_sensitivity group by driver order by span desc;
quit;

data work.ai_contract;
 length design $28 payer $30;
 do loss=50000,250000,1000000;
 do policy=0 to 1;
   design=ifc(policy,'Bundle: trigger met','Existing coverage');
   bundle=policy*min(&limit,max(0,&retained*loss-&deductible));
   payer='Existing carrier'; dollars=(1-&retained)*loss; output;
   payer='Bundled insurer'; dollars=bundle; output;
   payer='Buyer'; dollars=&retained*loss-bundle; output;
 end; end;
run;

options orientation=landscape;
ods pdf file="&root/Output/irmii_ai_insurance_model.pdf" style=pearl;
ods graphics on / width=9in height=5.4in;
title 'Physician malpractice payment reports, 2011-2025';
footnote 'Groups overlap. Counts measure reporting volume. Eligible scans and clinical errors are unobserved.';
proc sgplot data=work.ai_annual;
 series x=year y=reports / group=cohort markers;
 yaxis type=log label='Payment reports (log scale)';
run;
title 'How large are typical and upper-tail payments?';
footnote 'Each percentile uses positive recorded payments in that cohort and year, expressed in 2025 dollars.';
proc sgpanel data=work.ai_annual;
 panelby cohort / columns=3;
 series x=year y=median_pay / legendlabel='Median';
 series x=year y=p90_pay / legendlabel='90th percentile';
 rowaxis valuesformat=dollar12.;
run;
title 'Observed strict imaging tail and hospital cost benchmarks';
footnote 'Top share uses the largest tenth of positive imaging payments (rounded up). CMS premiums are hospital-wide.';
proc print data=work.ai_tail noobs; format total largest dollar18. top_share percent8.1; run;
proc print data=work.ai_cms noobs; format median_rad_cost median_premium dollar14.; run;
title 'Buyer and insurance assumptions used in the scenarios';
footnote 'Illustrative inputs. Assistive assumes 20% fewer paid reports and unchanged severity; autonomous assumes 30% fewer and 10% higher severity.';
data work.ai_inputs;
 length assumption $55;
 assumption='Annual eligible scans'; value=&scans; output;
 assumption='Baseline paid reports per 100000 eligible scans'; value=&reports_per_100k; output;
 assumption='Addressable fraction'; value=&addressable; output;
 assumption='Buyer retained fraction'; value=&retained; output;
 assumption='Workflow dollars saved per eligible scan'; value=&workflow_per_scan; output;
 assumption='Annual oversight and implementation dollars'; value=&oversight; output;
 assumption='Annual developer cost per account'; value=&developer_cost; output;
 assumption='Developer target margin'; value=&developer_margin; output;
 assumption='Annual insurer admin and risk allowance'; value=&insurance_expenses; output;
 assumption='Insurer target margin'; value=&insurer_margin; output;
 assumption='Coverage trigger probability on eligible reports'; value=&trigger_probability; output;
 assumption='Deductible on retained loss'; value=&deductible; output;
 assumption='Per-claim policy limit'; value=&limit; output;
run;
proc print data=work.ai_inputs noobs; format value comma14.2; run;
title 'Maximum annual AI price before adding bundled coverage';
footnote 'Hypothetical buyer. Positive dollars include workflow value and retained avoided losses, less oversight.';
proc sgplot data=work.ai_grid;
 heatmapparm x=frequency_reduction y=severity_change colorresponse=ceiling /
 colormodel=(cxe9f2f5 cx2d8291 cx10354a);
 format frequency_reduction severity_change percent8. ceiling dollar12.;
 xaxis label='Reduction in paid-report frequency on addressable cases';
 yaxis label='Change in average severity on addressable cases';
run;
title 'Can the hospital, developer and insurer all meet their price requirements?';
footnote 'A feasible annual price lies between the combined floor and the buyer ceiling when the ceiling is higher.';
proc sgplot data=work.ai_prices;
 scatter y=scenario x=floor / legendlabel='Combined price floor' markerattrs=(symbol=squarefilled);
 scatter y=scenario x=buyer_max / legendlabel='Hospital ceiling' markerattrs=(symbol=circlefilled);
 xaxis grid valuesformat=dollar12. label='Annual package price';
run;
proc print data=work.ai_prices noobs; var scenario developer_min insurer_min buyer_max room;
 format developer_min insurer_min buyer_max room dollar12.; run;
title 'Who pays a triggered claim under each contract?';
footnote 'Illustrative payment allocation. Untriggered claims follow existing coverage. Legal fault is outside this calculation.';
proc sgpanel data=work.ai_contract;
 panelby loss / columns=3;
 vbar design / response=dollars group=payer groupdisplay=stack;
 format loss dollars dollar12.;
run;
title 'Which assumptions move the assistive bundle across break-even?';
footnote 'One input at a time at 50% and 150% of base. Positive headroom supports all modeled margins.';
proc sgplot data=work.ai_ranges;
 highlow y=driver low=low high=high / type=bar;
 refline 0 / axis=x;
 yaxis discreteorder=data reverse;
 xaxis grid valuesformat=dollar12. label='Annual buyer ceiling minus supplier floor';
run;
title; footnote; ods pdf close;
libname src clear;

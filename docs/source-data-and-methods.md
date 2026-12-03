# Source Data and Methods

This project describes historical radiology costs, hospital malpractice premiums, and physician malpractice payments. It uses those observations as context for an illustrative model of radiology AI and bundled malpractice insurance. The focused charts and scenario model cover 2011–2025.

## Source data

| Source | Files used by SAS | What they provide |
| --- | --- | --- |
| [HRSA National Practitioner Data Bank Public Use Data File](https://www.npdb.hrsa.gov/servlet/PublicUseFileServlet) | `NPDB_PHYSICIAN_ALLRPTS_2607.CSV` | Physician malpractice payment and adverse action reports. Obtain the physician CSV through the official download page and accept the applicable Data Use Agreement. |
| [CMS Hospital Cost Reports](https://www.cms.gov/data-research/statistics-trends-and-reports/cost-reports) | `prds_hosp10_yrYYYY.sas7bdat` | Annual CMS-2552-10 hospital cost report extracts, including radiology cost centers and hospital-wide operating expenses. |
| [CMS Hospital Cost Reports](https://www.cms.gov/data-research/statistics-trends-and-reports/cost-reports) | `IME_GMEYYYY.CSV` | Optional annual hospital teaching-payment data joined by cost report record number. The build can proceed for years without this file. |

Keep the downloaded data and generated SAS tables outside Git. To reproduce a specific run, record the source release or download date and the hospital file years used. The NPDB filename above identifies the input expected by this version of the build.

## Run the analysis

Set the project path at the top of each SAS program. Put the NPDB CSV and annual hospital SAS files in `Input Data/`. Put any IME/GME files in `Input Data/CMS IME/`. Create the `Output Data/` directory before running the build.

1. Run [build_master_hosp_npdb_2010_2026_corrected.sas](../sas/build_master_hosp_npdb_2010_2026_corrected.sas). It creates `npdb_physician_clean`, `state_npdb_summary`, `hosp_cost_master`, and `state_hosp_exposure` in `Output Data/`. It also creates a comparative view joining hospital and NPDB summaries by state and year.
2. Run [irmii_radiology_focused_charts.sas](../sas/irmii_radiology_focused_charts.sas) to create `Output/irmii_focused_research_charts.pdf`.
3. Run [irmii_ai_insurance_model.sas](../sas/irmii_ai_insurance_model.sas) to create `Output/irmii_ai_insurance_model.pdf`. If the build log shows a timestamped NPDB detail table, set `detail_member` in both reporting programs to that table name.

## Methods

### NPDB malpractice payments

- The analysis groups reports by original report year (`ORIGYEAR`). The unit counted is a payment report. A single case can generate multiple reports.
- **Strict imaging** requires allegation code `321` in either allegation field. **Broad diagnostic** uses codes `101`, `200`, `323`, `108`, `310`, and `321` in either field. Both groups consist of payment reports, and the broad group includes the strict group. These are project definitions based on allegations.
- Payment severity uses `TOTALPMT` when available and `PAYMENT` otherwise. The build converts positive amounts to 2025 dollars using its CPI-U factors. The charts compute medians and 90th percentiles from individual reports with positive recorded amounts.

### Hospital costs and comparisons

- The build keeps one cost report per provider and year, prioritizing longer reporting periods and breaking ties by report status and record number.
- Hospital radiology cost sums five Worksheet B Part I, column 26 cost centers on lines 54–58. Hospital malpractice premiums use Worksheet S-2 Part I, line 118.01, column 1. That premium field covers the hospital as a whole. [CMS-2552-10 form and specifications](https://www.cms.gov/files/document/r24p240i.pdf)
- The focused charts compare changes in inflation-adjusted totals using a 2011 index of 100. The CMS and NPDB series describe different populations. Changes in which hospitals report can affect the CMS totals.

### AI and insurance scenarios

The model uses observed strict imaging payment sizes and editable assumptions for scan volume, reports per scan, the share of losses the tool could address, workflow savings, and the buyer's retained share. It estimates a buyer's price ceiling and the minimum prices needed to cover modeled developer and insurer costs and margins. The bundled insurance example also uses an assumed coverage trigger, deductible, and per-claim limit.

## Interpretation

The historical data show reported payments and hospital financial measures. The sources lack AI deployment dates, eligible scan counts, and hospital identifiers that can link an NPDB payment to a specific facility. The scenario results show what follows from the chosen assumptions. Estimating the effect of AI on clinical errors or malpractice payments would require deployment and outcome data with a credible comparison group.

{\rtf1\ansi\ansicpg1252\cocoartf2870
\cocoatextscaling0\cocoaplatform0{\fonttbl\f0\fswiss\fcharset0 Helvetica;}
{\colortbl;\red255\green255\blue255;}
{\*\expandedcolortbl;;}
\margl1440\margr1440\vieww11520\viewh8400\viewkind0
\pard\tx720\tx1440\tx2160\tx2880\tx3600\tx4320\tx5040\tx5760\tx6480\tx7200\tx7920\tx8640\pardirnatural\partightenfactor0

\f0\fs24 \cf0 # IRMII Radiology Liability and AI Insurance Research\
\
This background project builds a historical baseline for hospital costs and physician malpractice reports, in order to eventually explore hypothetical insurance scenarios for the AI tools in radiology.\
\
## Programs\
\
1. `sas/build_master_dataset_hosp_npdb_2010_2026.sas` builds the hospital and NPDB datasets.\
2. `sas/irmii_radiology_focused_charts.sas` creates descriptive charts from the build outputs.\
3. `sas/radiology_insurance_counterfactual_model.sas` models hypothetical AI effects, insurance coverage, and break-even prices.\
\
## Data\
\
The programs use NPDB Public Use File and CMS hospital cost report data. Raw data files are kept outside this repository. See `docs/source-data-and-methods.md` for source links, dataset dates, and acquisition instructions.\
\
## Limitations\
\
The data provide historical hospital financial measures and reported malpractice payments. They do not identify AI use, all clinical errors, or a hospital for each NPDB payment. AI effects and policy terms in the scenario model are assumptions that should be replaced with pilot or underwriting evidence.}
## HPC Workflow: Epidemic Model Scenarios Playground
##
## Define a workflow to run `netsim` via the scenario API on the HPC

# Restart R before running this script (Ctrl_Shift_F10 / Cmd_Shift_0)


# Setup ------------------------------------------------------------------------
library(slurmworkflow)
library(EpiModelHPC)
library(EpiModelHIV)
library(dplyr)

hpc_context <- TRUE
source("R/shared_variables.R", local = TRUE)
source("R/B-model_dev/z-context.R", local = TRUE)
source("R/hpc_configs.R", local = TRUE)

max_cores <- 8

# Process ----------------------------------------------------------------------

# Necessary files
source("R/netsim_settings.R", local = TRUE)

# Control settings
control <- control_msm(
  set.control.tergm = control_tergm_sim(),
  nsteps = year_steps * 70
)

# Workflow creation
wf <- make_em_workflow("module_dev", override = TRUE)

# Define test scenarios
scenarios_df <- tibble(
  .scenario.id    = c("scenario_1", "scenario_2"),
  .at             = 1,
  # Reciprocals of the pre-4.0 rate grid (0.004/0.005 and 0.007/0.008).
  hiv.test.int_1 = c(200, 250),
  hiv.test.int_2 = c(200, 250),
  hiv.test.int_3 = c(125, 143)
)
# or read them from CSV
# scenarios_df <- read.csv("./data/input/scenarios.csv")

scenarios_list <- EpiModel::create_scenario_list(scenarios_df)

wf <- add_workflow_step(
  wf_summary = wf,
  step_tmpl = step_tmpl_netsim_scenarios(
    path_to_est, param, init, control,
    scenarios_list = scenarios_list,
    output_dir = calib_dir,
    n_rep = 32,
    n_cores = max_cores,
    max_array_size = 500,
    setup_lines = hpc_node_setup
  ),
  sbatch_opts = list(
    "cpus-per-task" = max_cores,
    "time" = netsim_time,
    "mem-per-cpu" = netsim_mem_per_cpu
  )
)

# Process calibrations
wf <- add_workflow_step(
  wf_summary = wf,
  step_tmpl = step_tmpl_merge_netsim_scenarios_tibble(
    sim_dir = calib_dir,
    output_dir = fs::path(scenarios_dir, "merged_tibbles"),
    steps_to_keep = year_steps * 10, # keep the last 10 years
    cols = dplyr::everything(), # keep all columns
    n_cores = max_cores,
    setup_lines = hpc_node_setup
  ),
  sbatch_opts = list(
    "cpus-per-task" = max_cores,
    "time" = "02:00:00",
    "mem-per-cpu" = "5G"
  )
)

# Email when the workflow finishes or stops. Must come after the last step.
notify_em_workflow(wf)

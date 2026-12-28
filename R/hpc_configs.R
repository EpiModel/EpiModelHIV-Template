## HPC related configuration
##
## This script should not be run directly. But `sourced` from the
## scripts that interact with the HPC (the `workflow-*.R` ones)

hpc_node_setup <- c(
  ". /projects/epimodel/spack/share/spack/setup-env.sh",
  "spack unload -a",
  "spack load r@4.5.1",
  # Raise the floor of R's heap so that R collects garbage less often. At 100k
  # nodes this takes 17 to 20% off each time step on the cluster, with
  # identical output (EpiModel/EpiModelHIV-p#429). R reads these variables only
  # when it starts, so they are exported here, before `Rscript`, and not set
  # from R. Each R process may then hold up to 1 GB more memory: a task of 8
  # simulations grows from about 9 to 13 GB, inside the 40 GB it requests at
  # 5 GB per CPU (`netsim_mem_per_cpu` below).
  "export R_VSIZE=1G R_NSIZE=5M"
)

# Wall time and memory per CPU of every workflow step that runs `netsim`, a
# task of 8 simulations. Eight hours is the most short-cpu allows, and a longer
# limit keeps a task off that partition's nodes. It is ample for the
# calibration period: tasks of 8 simulations over it took 1.4 to 3.1 hours at
# about 250,000 nodes (November 2026).
netsim_time <- "08:00:00"
netsim_mem_per_cpu <- "5G"

# `update_renv = TRUE` makes a lighter "renv.lock.hpc" file to be
# used on the HPC. This simplifies the setup by only installing
# what's required to run the model itself and not the packages used
# for analysis. Make sure to `push` this "renv.lock.hpc" file to
# your `git` repo before running the HPC workflows.
make_em_workflow <- function(wf_name, override = FALSE, update_renv = TRUE) {

  # Check that `mail-user` is configured
  hpc_mail_user <- Sys.getenv("HPC_MAIL_USER", unset = "")
  if (!nzchar(hpc_mail_user)) {
    stop(
      "\n",
      "  The mail address for HPC notification is not correctly set.\n",
      "  Define the `HPC_MAIL_USER` variable in '.Renviron'.\n\n",
      "  Open '.Renviron' with: \n",
      "    `usethis::edit_r_environ(\"project\")`.\n\n",
      "  Write in it: \n",
      "    HPC_MAIL_USER=\"user@emory.edu\"\n\n",
      "  then save the file and restart R."
    )
  }
  message("HPC notifications will be mailed to:\n    \"", hpc_mail_user, "\"")

  # The HPC clone of this project must be on the same git branch as this local
  # copy: the renv restore step below stops if it is not. Read the branch with
  # the same git command that step uses.
  current_git_branch <- suppressWarnings(system2(
    "git", c("rev-parse", "--abbrev-ref", "HEAD"),
    stdout = TRUE, stderr = FALSE
  ))
  if (length(current_git_branch) != 1 ||
        current_git_branch %in% c("", "HEAD")) {
    stop(
      "\n",
      "  Could not read the git branch of this project.\n",
      "  Create workflows from the root of a git clone of the project that\n",
      "  is on a branch (not a detached HEAD). The HPC clone must be on the\n",
      "  same branch."
    )
  }
  message(
    "The HPC clone must be on the git branch:\n    \"", current_git_branch, "\""
  )

  # hetGP and minpack.lm are listed because no package here depends on them:
  # the Gaussian process stopping rules of the swfcalib calibration call them
  # on the HPC, and a snapshot of the other three alone would drop them from
  # the lockfile.
  if (update_renv) {
    renv::snapshot(
      packages = c("EpiModelHIV", "EpiModelHPC", "ARTnetData",
                   "hetGP", "minpack.lm"),
      lockfile = "renv.lock.hpc",
      prompt = FALSE
    )
  }

  wf_path <- paste0("workflows/", wf_name)
  if (override && fs::dir_exists(wf_path)) fs::dir_delete(wf_path)

  wf <- slurmworkflow::create_workflow(
    wf_name = wf_name,
    default_sbatch_opts = list(
      "partition" =
        "epimodel,short-cpu,day-long-cpu,week-long-cpu,month-long-cpu",
      "mail-type" = "FAIL",
      "mail-user" = hpc_mail_user
    )
  )

  # Update RENV on the HPC
  wf <- slurmworkflow::add_workflow_step(
    wf_summary = wf,
    step_tmpl = EpiModelHPC::step_tmpl_renv_restore(
      git_branch = current_git_branch,
      setup_lines = hpc_node_setup,
      lockfile = if (update_renv) "renv.lock.hpc" else NULL
    ),
    sbatch_opts = list(
      "mem" = "16G",
      "cpus-per-task" = 4,
      "time" = 180
    )
  )

  wf
}

# Set a finished workflow up to email what finished, or what stopped and why
# (see `?EpiModelHPC::swf_notify`). Call it after the last step, then start the
# workflow on the HPC, from the project root, with
#   ./workflows/<wf_name>/notify/notify.sh start
# With `start_workflow.sh` it runs the same, but only SLURM's own FAIL emails
# are sent.
#
# By default all the workflows of the project are reported together, one email
# per workflow. For a family of workflows, such as the parts of a scenario grid,
# give them a `campaign` name of their own, and a `group` to get one email per
# group.
notify_em_workflow <- function(wf, campaign = basename(getwd()), ...) {
  EpiModelHPC::swf_notify(
    wf,
    campaign = gsub("[^A-Za-z0-9._-]", "-", campaign),
    mail_to = Sys.getenv("HPC_MAIL_USER"),
    ...
  )
}

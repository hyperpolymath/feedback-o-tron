# Dialyzer warnings to ignore, one entry per warning with a reason.
# Empty on purpose: the Dialyzer CI step previously failed (no dialyxir
# dependency) behind continue-on-error, so there is no honest baseline
# to grandfather. Add entries only for warnings triaged as false
# positives, each with a comment saying why.
[]

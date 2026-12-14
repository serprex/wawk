{ print NF, $NF; $2 = "X"; print; NF = 2; print $0 "|" }

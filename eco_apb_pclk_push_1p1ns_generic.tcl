##############################################################
# GENERIC ECO: APB pclk Clock Push ~1.1ns
# Inverter cell : DCCKNTWAD12BWP240H8P57CPDLVT  (~32ps/pair)
# Pairs         : 35  -> ~1.12ns push
# Guideline     : Clock inverters only, ~100um between consecutive pairs
#
# HOW TO USE -- only 2 lines to change per block:
#   1. set target_pin  -> full hierarchical path to DOP CLKIN pin
#   2. set clk_name    -> clock name for timing report
#
# PLACEMENT ALGORITHM: NEAREST-NEIGHBOR CHAIN
# -----------------------------------------------
# Problem with old snake grid:
#   When a large macro blocks the block center, the fixed 5-col snake
#   assigns pairs alternating between left-strip (x=30) and right-strip
#   (x=330), causing 300+ um inter-pair hops (violates 100um guideline).
#
# New algorithm:
#   1. Build a FINE candidate grid (20um x-step, 10um y-step) over block
#   2. Remove all slots overlapping forbidden zones (macros + blockages)
#   3. Anchor (pair 1) = candidate nearest to DOP cell origin
#   4. Each pair[i+1] = nearest UNUSED candidate to pair[i]'s B-cell
#   This greedy nearest-neighbor naturally follows available strips,
#   keeping hops tight regardless of macro topology.
#
# Works on any block: efuse, gpio, misc, cpipe, etc.
# Source this file while the target block is open in FC.
##############################################################

# ============================================================
# USER INPUTS -- only these 2 lines need to change per block
# ============================================================
set target_pin  "pclk_pdop_par_loaks_misc/i_glbdrv/ctech_lib_glbdrvdiv1_dcdt/CLKOUT"
set clk_name    "apb_pclk"
# ============================================================

# --------------------------------------------------------
# 0. Parameters (tunable)
# --------------------------------------------------------
set inv_cell        "DCCKNTWAD12BWP240H8P57CPDLVT"
set num_pairs       20
set cell_width      3.0    ;# inverter footprint width  (um)
set cell_height     2.0    ;# inverter footprint height (um)
set macro_margin    2.0    ;# safety margin around macro bbox (um)
set edge_margin     30.0   ;# min distance from block edge (um)
set inv_ab_offset   5.0    ;# INV_A to INV_B within-pair x offset (um)

# Fine candidate grid: smaller step = denser options = more reachable targets
# Grid step: 10x10 balances runtime vs candidate density for 80-130um hop range
# (at 10um step, a 80-130um annulus contains ~100-400 candidates — more than enough)
set cand_x_step     10.0   ;# x spacing between candidate slots (um)
set cand_y_step     10.0   ;# y spacing between candidate slots (um)

# Lookahead threshold: only do neighbor-count scoring when in_range candidates are scarce.
# When there are many options the block is open and any pick is fine — just pick by ideal_hop.
set lookahead_threshold 40  ;# use lookahead only when <= this many in_range candidates

# Bounded-hop inter-pair distance constraints (B-cell of pair i -> A-cell of pair i+1)
set min_hop         80.0   ;# minimum allowed inter-pair distance (um)
set max_hop         130.0  ;# maximum allowed inter-pair distance (um)
set ideal_hop      [expr {($min_hop + $max_hop) / 2.0}]  ;# target midpoint (105um)

# Auto-derive from live design name + target_pin -- no hardcoding needed
set block_tag       [get_object_name [get_designs]]
set dop_cell        [join [lrange [split $target_pin "/"] 0 end-1] "/"]
set prefix          "clk_push_${block_tag}_${clk_name}"
set tmp_blkg_prefix "eco_tmp_${block_tag}_blkg"
set rpt_file        "after_eco_${block_tag}_${clk_name}_push_1p1ns.rpt"

echo ""
echo "================================================================"
echo "=== ECO: APB pclk Clock Push ~1.1ns  \[BOUNDED-HOP MODE: ${min_hop}-${max_hop}um\]"
echo "=== Block      : $block_tag"
echo "=== Target pin : $target_pin"
echo "=== DOP cell   : $dop_cell"
echo "=== Prefix     : $prefix"
echo "=== Clock      : $clk_name"
echo "=== Report     : $rpt_file"
echo "================================================================"

# --------------------------------------------------------
# Step 0a. DYNAMIC: Block dimensions + DOP cell location
# --------------------------------------------------------
echo ""
echo "=== Step 0: Querying block dimensions and DOP cell location ==="

set blk_width  [get_attribute [get_designs] width]
set blk_height [get_attribute [get_designs] height]
echo "  Block width  : $blk_width um"
echo "  Block height : $blk_height um"

echo "  DOP cell (exact): $dop_cell"
set dop_origin [get_attribute [get_flat_cells $dop_cell] origin]
set dop_x      [lindex $dop_origin 0]
set dop_y      [lindex $dop_origin 1]
echo "  DOP cell origin: ($dop_x, $dop_y)"

set x_lo [expr {$edge_margin}]
set y_lo [expr {$edge_margin}]
set x_hi [expr {$blk_width  - $edge_margin}]
set y_hi [expr {$blk_height - $edge_margin}]
echo "  Candidate grid range: x=\[$x_lo -> $x_hi\]  y=\[$y_lo -> $y_hi\]"

# --------------------------------------------------------
# Step 1. Collect forbidden zones + create temp macro blockages
# --------------------------------------------------------
echo ""
echo "=== Step 1: Collecting forbidden zones ==="

set forbidden_zones {}

# 1a. Existing placement blockages (FC bbox attr = flat {llx lly urx ury})
foreach_in_collection blk [get_placement_blockages] {
    set bb  [get_attribute $blk bbox]
    lappend forbidden_zones [list [lindex $bb 0] [lindex $bb 1] [lindex $bb 2] [lindex $bb 3]]
}

# 1b. Hard macros + margin -> temp hard blockages
# (FC boundary_bbox = nested {{llx lly} {urx ury}})
set tmp_blkg_idx 0
foreach_in_collection mac [get_flat_cells -filter "is_hard_macro == true"] {
    set mname [get_attribute $mac full_name]
    set bb    [get_attribute $mac boundary_bbox]
    set llx   [expr {[lindex [lindex $bb 0] 0] - $macro_margin}]
    set lly   [expr {[lindex [lindex $bb 0] 1] - $macro_margin}]
    set urx   [expr {[lindex [lindex $bb 1] 0] + $macro_margin}]
    set ury   [expr {[lindex [lindex $bb 1] 1] + $macro_margin}]
    lappend forbidden_zones [list $llx $lly $urx $ury]

    set bname "${tmp_blkg_prefix}_${tmp_blkg_idx}"
    set _bobj [create_placement_blockage \
        -bbox [list [list $llx $lly] [list $urx $ury]] \
        -type hard -name $bname]
    incr tmp_blkg_idx
    echo "  Macro: $mname  blocked: ($llx $lly) -> ($urx $ury)  \[$bname\]"
}
echo "  Total forbidden zones: [llength $forbidden_zones]  (temp blockages: $tmp_blkg_idx)"

# --------------------------------------------------------
# Helpers
# --------------------------------------------------------
proc overlaps_forbidden {cx cy cw ch zones} {
    set c_urx [expr {$cx + $cw}]
    set c_ury [expr {$cy + $ch}]
    foreach z $zones {
        if {!($c_urx <= [lindex $z 0] || $cx >= [lindex $z 2] ||
               $c_ury <= [lindex $z 1] || $cy >= [lindex $z 3])} {
            return 1
        }
    }
    return 0
}

proc xy_dist {ax ay bx by} {
    return [expr {sqrt(($bx-$ax)*($bx-$ax)+($by-$ay)*($by-$ay))}]
}

proc cell_origin {cell_name} {
    set leaf [lindex [split $cell_name "/"] end]
    return [get_attribute [get_flat_cells *${leaf}] origin]
}

# --------------------------------------------------------
# Step 2. Build fine candidate grid (all valid slots in block)
# --------------------------------------------------------
echo ""
echo "=== Step 2: Building fine candidate grid (${cand_x_step}um x ${cand_y_step}um step) ==="

set all_candidates {}
set y $y_lo
while {$y <= $y_hi} {
    set x $x_lo
    while {$x <= $x_hi} {
        set xb [expr {$x + $inv_ab_offset}]
        if {$xb <= $x_hi} {
            if {![overlaps_forbidden $x  $y $cell_width $cell_height $forbidden_zones] &&
                ![overlaps_forbidden $xb $y $cell_width $cell_height $forbidden_zones]} {
                lappend all_candidates [list $x $y]
            }
        }
        set x [expr {$x + $cand_x_step}]
    }
    set y [expr {$y + $cand_y_step}]
}
set total_cands [llength $all_candidates]
echo "  Total valid candidate slots: $total_cands  (need: $num_pairs)"

if {$total_cands < $num_pairs} {
    echo "ERROR: Not enough slots ($total_cands < $num_pairs)."
    echo "  Reduce cand_x_step/cand_y_step or edge_margin and retry."
    return
}

# --------------------------------------------------------
# Step 3. BOUNDED-HOP CHAIN SELECTION
#   - Anchor = slot nearest to DOP cell origin (no hop constraint on pair 1)
#   - pair[i+1] = unused slot with dist in [min_hop, max_hop] from pair[i]'s B-cell
#   - 1-level lookahead: prefer slots that maximise onward options (avoids dead ends)
#   - Among equal-lookahead candidates: prefer slot closest to ideal_hop distance
#   - Naturally follows free strips around macros in any direction (not snake-constrained)
# --------------------------------------------------------
echo ""
echo "=== Step 3: Bounded-hop chain selection (min=${min_hop}um  max=${max_hop}um  ideal=${ideal_hop}um) ==="

array unset used_slots

# Find anchor: slot nearest to DOP (unconstrained — first pair just needs to be close)
set best_start_idx -1
set best_start_dist 1e9
set idx 0
foreach cand $all_candidates {
    set d [xy_dist $dop_x $dop_y [lindex $cand 0] [lindex $cand 1]]
    if {$d < $best_start_dist} { set best_start_dist $d; set best_start_idx $idx }
    incr idx
}
set used_slots($best_start_idx) 1
set chain_coords [list [lindex $all_candidates $best_start_idx]]

set anchor [lindex $all_candidates $best_start_idx]
echo "  Anchor pair 1: ([lindex $anchor 0], [lindex $anchor 1])  dist_to_DOP=[format %.1f $best_start_dist]um"

set prev_bx [expr {[lindex $anchor 0] + $inv_ab_offset}]
set prev_by [lindex $anchor 1]
set max_hop_seen 0.0
set chain_ok 1

for {set i 2} {$i <= $num_pairs} {incr i} {

    # --- Collect all unused candidates in [min_hop, max_hop] from current B-cell ---
    set in_range {}
    set sidx 0
    foreach cand $all_candidates {
        if {![info exists used_slots($sidx)]} {
            set cx [lindex $cand 0]
            set cy [lindex $cand 1]
            set d  [xy_dist $prev_bx $prev_by $cx $cy]
            if {$d >= $min_hop && $d <= $max_hop} {
                lappend in_range [list $sidx $cx $cy $d]
            }
        }
        incr sidx
    }

    if {[llength $in_range] == 0} {
        echo "  ERROR: Pair $i — no candidate in \[${min_hop}, ${max_hop}\]um from ($prev_bx, $prev_by)"
        echo "         Try reducing min_hop, increasing max_hop, or reducing edge_margin."
        set chain_ok 0
        break
    }

    # --- Scoring: lookahead only when candidates are scarce, else pick by ideal_hop ---
    set n_in_range [llength $in_range]

    if {$n_in_range <= $lookahead_threshold} {
        # SCARCE: 1-level lookahead — score by onward options to avoid dead ends
        set scored {}
        foreach entry $in_range {
            set cidx [lindex $entry 0]
            set cx   [lindex $entry 1]
            set cy   [lindex $entry 2]
            set d    [lindex $entry 3]
            set dev  [expr {abs($d - $ideal_hop)}]
            set nbrs 0
            set sidx2 0
            foreach cand2 $all_candidates {
                if {$sidx2 != $cidx && ![info exists used_slots($sidx2)]} {
                    set nd [xy_dist $cx $cy [lindex $cand2 0] [lindex $cand2 1]]
                    if {$nd >= $min_hop && $nd <= $max_hop} { incr nbrs }
                }
                incr sidx2
            }
            lappend scored [list $cidx $cx $cy $d $dev $nbrs]
        }
        set sorted [lsort -integer -decreasing -index 5 $scored]
        set best_nbrs [lindex [lindex $sorted 0] 5]
        set top_candidates {}
        foreach entry $sorted {
            if {[lindex $entry 5] == $best_nbrs} { lappend top_candidates $entry }
        }
        set top_candidates [lsort -real -increasing -index 4 $top_candidates]
        set chosen [lindex $top_candidates 0]
    } else {
        # ABUNDANT: skip lookahead — just pick closest to ideal_hop (fast O(n))
        set best_dev 1e9
        set chosen {}
        foreach entry $in_range {
            set dev [expr {abs([lindex $entry 3] - $ideal_hop)}]
            if {$dev < $best_dev} { set best_dev $dev; set chosen $entry }
        }
        # pad to 6 elements (no nbrs count) for uniform access below
        lappend chosen -1
    }

    set chosen_idx [lindex $chosen 0]
    set cx         [lindex $chosen 1]
    set cy         [lindex $chosen 2]
    set hop        [lindex $chosen 3]
    set nbrs       [lindex $chosen 5]

    set used_slots($chosen_idx) 1
    lappend chain_coords [list $cx $cy]
    if {$hop > $max_hop_seen} { set max_hop_seen $hop }

    if {$nbrs == -1} {
        echo "  Pair $i: ($cx,$cy)  hop=[format %.1f $hop]um  in_range=$n_in_range  OK"
    } else {
        echo "  Pair $i: ($cx,$cy)  hop=[format %.1f $hop]um  onward_options=$nbrs  OK(lookahead)"
    }

    set prev_bx [expr {$cx + $inv_ab_offset}]
    set prev_by $cy
}

echo ""
if {$chain_ok} {
    echo "  Chain assigned: [llength $chain_coords] / $num_pairs  |  Max hop: [format %.1f $max_hop_seen] um"
} else {
    echo "  Chain ABORTED at pair [llength $chain_coords] / $num_pairs — see ERROR above."
    return
}

# --------------------------------------------------------
# Step 4. Insert inverter pairs (series chain on target pin)
# --------------------------------------------------------
echo ""
echo "=== Step 4: Inserting $num_pairs inverter pairs on $target_pin ==="

array unset eco_cell_map
for {set i 1} {$i <= $num_pairs} {incr i} {
    set result [add_buffer -lib_cell $inv_cell \
        -inverter_pair \
        -new_cell_names "${prefix}_inv_${i}" \
        -new_net_names  "${prefix}_net_${i}" \
        [get_pins $target_pin]]
    set cell_a [get_object_name [index_collection $result 0]]
    set cell_b [get_object_name [index_collection $result 1]]
    set eco_cell_map($i) [list $cell_a $cell_b]
    echo "  Inserted pair $i : $cell_a / $cell_b"
}
echo "=== Insertion complete ==="

# --------------------------------------------------------
# Step 5. Place cells at chain coordinates (NO fixing — legalize will handle)
# --------------------------------------------------------
echo ""
echo "=== Step 5: Placing ECO cells (no physical_status fix — legalization will resolve overlaps) ==="

for {set i 1} {$i <= $num_pairs} {incr i} {
    set slot   [lindex $chain_coords [expr {$i-1}]]
    set x      [lindex $slot 0]
    set y      [lindex $slot 1]
    set xb     [expr {$x + $inv_ab_offset}]
    set cell_a [lindex $eco_cell_map($i) 0]
    set cell_b [lindex $eco_cell_map($i) 1]

    set_cell_location -coordinates [list $x $y]  -orientation N [get_cells $cell_a]
    set_cell_location -coordinates [list $xb $y] -orientation N [get_cells $cell_b]

    echo "  Placed pair $i: A@($x,$y)  B@($xb,$y)"
}
echo "=== Placement complete (cells are placed, NOT fixed — legalization free to move off macros) ==="

# --------------------------------------------------------
# Step 6. Remove ONLY temp eco blockages
# --------------------------------------------------------
echo ""
echo "=== Step 6: Removing temporary macro blockages ==="
set removed_count 0
foreach_in_collection tmp_blk [get_placement_blockages "${tmp_blkg_prefix}_*"] {
    set bname [get_attribute $tmp_blk name]
    remove_placement_blockage $tmp_blk
    echo "  Removed: $bname"
    incr removed_count
}
echo "  $removed_count temporary blockages removed."

# --------------------------------------------------------
# Step 7. Incremental legalization
# --------------------------------------------------------
echo ""
echo "=== Step 7: Incremental legalization ==="
connect_pg_net -automatic
commit_upf


legalize_placement -incremental

# --------------------------------------------------------
# Step 8. Post-legalization displacement check
#   - Compares each ECO cell's legalized location vs intended chain coord
#   - Reports inter-pair distances
#   - Prints TOP 10 displacement violators (sorted by displacement)
# --------------------------------------------------------
echo ""
echo "=== Step 8: Post-legalization displacement check ==="

set displacement_warnings 0
set all_displacements {}   ;# list of {displacement pair_idx cell_name intended_x intended_y actual_x actual_y}

for {set i 1} {$i <= $num_pairs} {incr i} {
    set cell_a  [lindex $eco_cell_map($i) 0]
    set cell_b  [lindex $eco_cell_map($i) 1]
    set slot    [lindex $chain_coords [expr {$i-1}]]
    set tgt_ax  [lindex $slot 0]
    set tgt_ay  [lindex $slot 1]
    set tgt_bx  [expr {$tgt_ax + $inv_ab_offset}]
    set tgt_by  $tgt_ay

    # Actual post-legalization locations
    set oa      [cell_origin $cell_a]
    set ob      [cell_origin $cell_b]
    set act_ax  [lindex $oa 0]
    set act_ay  [lindex $oa 1]
    set act_bx  [lindex $ob 0]
    set act_by  [lindex $ob 1]

    # Displacement from intended target
    set disp_a  [xy_dist $tgt_ax $tgt_ay $act_ax $act_ay]
    set disp_b  [xy_dist $tgt_bx $tgt_by $act_bx $act_by]

    lappend all_displacements [list $disp_a $i $cell_a $tgt_ax $tgt_ay $act_ax $act_ay]
    lappend all_displacements [list $disp_b $i $cell_b $tgt_bx $tgt_by $act_bx $act_by]

    # intra-pair distance (A to B after legalization)
    set d_ab [xy_dist $act_ax $act_ay $act_bx $act_by]
    if {$d_ab > 20.0} {
        echo "  WARNING Pair $i: intra dist=[format %.3f $d_ab]um (>20um)"
        incr displacement_warnings
    } else {
        echo "  OK      Pair $i: intra dist=[format %.3f $d_ab]um  A@($act_ax,$act_ay) B@($act_bx,$act_by)"
    }

    # inter-pair distance (B of i -> A of i+1)
    if {$i < $num_pairs} {
        set next_a  [lindex $eco_cell_map([expr {$i+1}]) 0]
        set oc      [cell_origin $next_a]
        set d_inter [xy_dist $act_bx $act_by [lindex $oc 0] [lindex $oc 1]]
        if      {$d_inter >= $min_hop && $d_inter <= $max_hop} {
                            echo "  OK      Pair $i->[expr {$i+1}]: inter=[format %.1f $d_inter]um  (in \[${min_hop}-${max_hop}\]um)" } \
        elseif  {$d_inter < $min_hop}  { echo "  CAUTION Pair $i->[expr {$i+1}]: inter=[format %.1f $d_inter]um  (<${min_hop}um min)"; incr displacement_warnings } \
        else                           { echo "  WARNING Pair $i->[expr {$i+1}]: inter=[format %.1f $d_inter]um  (>${max_hop}um max)"; incr displacement_warnings }
    }
}

# ---- TOP 10 DISPLACEMENT VIOLATORS ----
echo ""
echo "  --- TOP 10 displacement violators (target vs legalized location) ---"

# Sort descending by displacement (first element of each sub-list)
set sorted_displacements [lsort -real -decreasing -index 0 $all_displacements]

set rank 1
foreach entry $sorted_displacements {
    if {$rank > 10} break
    set disp    [lindex $entry 0]
    set pidx    [lindex $entry 1]
    set cname   [lindex $entry 2]
    set tx      [lindex $entry 3]
    set ty      [lindex $entry 4]
    set ax      [lindex $entry 5]
    set ay      [lindex $entry 6]
    echo "  \#$rank  Pair $pidx  disp=[format %.3f $disp]um  $cname"
    echo "         target=($tx,$ty)  actual=($ax,$ay)"
    incr rank
}

echo ""
echo "  Displacement summary: Block=$block_tag  Warnings=$displacement_warnings"
echo "=== Displacement check complete ==="
echo ""
echo ">>> Review displacements above."
echo ">>> If OK: set physical_status manually as needed, then uncomment Step 10 + Step 11."

# --------------------------------------------------------
# Step 9. Placement verification
# --------------------------------------------------------
echo ""
echo "=== Step 9: Placement verification ==="
for {set i 1} {$i <= $num_pairs} {incr i} {
    set cell_a [lindex $eco_cell_map($i) 0]
    set cell_b [lindex $eco_cell_map($i) 1]
    echo "  Pair $i: A=$cell_a@[cell_origin $cell_a]  B=$cell_b@[cell_origin $cell_b]"
}
set_attribute [get_flat_cells *apb_pclk_inv*] -name physical_status -value fixed
# --------------------------------------------------------
# Step 10. Route new clock push nets
#          *** UNCOMMENT AFTER REVIEWING DISPLACEMENT REPORT ***
# --------------------------------------------------------
# echo ""
# echo "=== Step 10: Routing new clock push nets ==="
# set new_nets {}
# for {set i 1} {$i <= $num_pairs} {incr i} {
#     lappend new_nets "${prefix}_net_${i}"
#     lappend new_nets "${prefix}_net_${i}_1"
# }
# route_eco -nets [get_nets $new_nets] -reroute modified_nets_only

# --------------------------------------------------------
# Step 11. Clock timing report after ECO
#          *** UNCOMMENT AFTER REVIEWING DISPLACEMENT REPORT ***
# --------------------------------------------------------
# echo ""
# echo "=== Step 11: Clock timing report after ECO ==="
# redirect $rpt_file {
#     report_clock_timing -type latency -verbose -launch -nworst 1 -setup -clock $clk_name
# }
# echo "=== ECO COMPLETE: Report saved: $rpt_file ==="


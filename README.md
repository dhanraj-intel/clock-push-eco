# Clock Push ECO — Automated Inverter-Chain Placement for Fusion Compiler

A Synopsys Fusion Compiler TCL script that automates the physical placement of inverter-chain clock push ECOs, handling macro-aware candidate grid generation and bounded-hop pair chaining.

---

## Problem

In late-stage physical design, clock paths sometimes need a deliberate delay push (e.g., 1.1ns) to fix hold violations or meet interface timing constraints. The standard approach is to insert a chain of inverter pairs on the clock net.

**Without this script**, an engineer must:
- Manually identify legal placement sites in the FC GUI, avoiding all macros and placement blockages
- Place 20–35 inverter pairs one by one
- Ensure each consecutive pair is ~100um apart — measured and adjusted manually
- Repeat for every block that needs the push
- This process takes **2–4 hours per block** and is highly error-prone

**With this script**, the engineer specifies 3 parameters and sources the file — the entire placement is done automatically in seconds.

---

## What the Script Automates

- **Macro-aware candidate grid**: Builds a fine-grained placement grid over the block, removing all slots that overlap hard macros (with safety margin), existing placement blockages, and block edges
- **Bounded-hop nearest-neighbor chain**: Selects placement sites using a greedy nearest-neighbor algorithm constrained to 80–130um inter-pair hops — naturally follows available strips around macros in any direction
- **1-level lookahead**: Avoids dead ends by preferring candidates that maximize onward placement options
- **Automatic cell creation and placement**: Creates and places all inverter pairs with correct orientation in Fusion Compiler
- **Post-ECO timing report**: Runs timing on the pushed clock path and saves a report

---

## Usage

Open the target block in Fusion Compiler, then:

```tcl
# 1. Set your 3 parameters (only these change per block)
set target_pin  "pclk_pdop_par_loaks_misc/i_glbdrv/ctech_lib_glbdrvdiv1_dcdt/CLKOUT"
set clk_name    "apb_pclk"
set num_pairs   35        ;# based on push needed / ~34ps per pair for this cell

# 2. Source the script
source eco_apb_pclk_push_1p1ns_generic.tcl
```

### Parameter Guide

| Parameter | What it is | Who determines it |
|---|---|---|
| `target_pin` | Hierarchical path to the clock driver output pin | Engineer (from design hierarchy) |
| `clk_name` | Clock name as defined in SDC | Engineer (from timing constraints) |
| `num_pairs` | Number of inverter pairs = push_ns / ps_per_pair | Engineer (e.g., 1100ps / 34ps ≈ 35) |

---

## Algorithm: Bounded-Hop Nearest-Neighbor Chain

```
1. Build fine candidate grid (10um x 10um step) over block
2. Remove all slots overlapping: hard macros + margin, placement blockages, block edges
3. Anchor pair 1 = candidate nearest to target DOP cell
4. Each pair[i+1] = nearest unused candidate to pair[i]'s B-cell, within [80, 130um]
5. 1-level lookahead: prefer candidate that maximizes onward options (avoids dead ends)
6. Place all pairs in Fusion Compiler with correct cell type and orientation
```

This naturally navigates fragmented placement strips in macro-heavy blocks without requiring manual site selection.

---

## Key Parameters (Tunable)

| Parameter | Default | Description |
|---|---|---|
| `inv_cell` | `DCCKNTWAD12BWP240H8P57CPDLVT` | Inverter lib cell (~34ps per pair) |
| `min_hop` | 80um | Minimum inter-pair distance |
| `max_hop` | 130um | Maximum inter-pair distance |
| `macro_margin` | 2um | Safety margin around macro bbox |
| `edge_margin` | 30um | Min distance from block edge |
| `cand_x_step` | 10um | Candidate grid x resolution |
| `cand_y_step` | 10um | Candidate grid y resolution |

---

## Requirements

- Synopsys Fusion Compiler (fc_shell or GUI)
- Target block loaded and floorplan complete
- TCL 8.5+

---

## About

**Domain**: Physical Design / Late-Stage Clock ECO  
**Tool**: Synopsys Fusion Compiler  
**Contact**: dhanraj.bhukya@intel.com  
**License**: Proprietary — Internal use only

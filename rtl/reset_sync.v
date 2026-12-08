// ============================================================================
// reset_sync.v  --  Asynchronous-assert, synchronous-release reset conditioner.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - module <name> (...); ... endmodule : Defines a reusable hardware block.
//       The port list declares inputs (`input wire`) and outputs (`output wire`).
//       `wire` means a continuous connection (no stored state of its own).
//   - `reg r1 = 1'b1;` : Declares a 1-bit flip-flop/register (`reg` in Verilog
//       means a variable that can hold state or be assigned in procedural blocks;
//       inside `always @(posedge ...)` it synthesizes to a flip-flop). `= 1'b1`
//       sets its power-up initialization value (1-bit binary '1').
//   - `(* altera_attribute = "..." *)` : A Verilog attribute placed right
//       before a declaration to pass a synthesis/fitting hint to Intel Quartus.
//       `FORCED_IF_ASYNCHRONOUS` (with underscores, as in Intel's own
//       altera_std_synchronizer) tells Quartus these registers form a
//       synchronizer chain, so it places them close together.
//   - `always @(posedge clk or negedge arst_n) begin ... end` : A procedural
//       block that executes whenever `clk` transitions 0->1 (`posedge`) OR
//       `arst_n` transitions 1->0 (`negedge`).
//   - `!arst_n` : Logical NOT (`!` turns 0 into 1 and 1 into 0).
//   - `<=` : Non-blocking assignment. All `<=` statements inside the same `always`
//       block evaluate their right-hand sides using OLD values first, then
//       update all left-hand targets together at the end of the step—just like
//       real flip-flops updating on a clock edge.
//   - `assign rst = r2;` : Continuous assignment; drives `rst` with `r2`.
//
// Why this circuit exists:
//   Asserts active-high `rst` immediately when `arst_n` drops low, but waits
//   for two rising edges of `clk` after `arst_n` goes high before releasing
//   `rst` back to 0. Every clock domain gets its own `reset_sync` instance.
// ============================================================================
module reset_sync (
    input  wire clk,      // Destination clock for this reset domain
    input  wire arst_n,   // Asynchronous active-low reset input (e.g. KEY[0] & pll_locked)
    output wire rst       // Synchronized active-high reset output for 'clk' domain
);
    // Stage 1 reset flip-flop; starts at 1'b1 on FPGA configuration/power-up.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg r1 = 1'b1;

    // Stage 2 reset flip-flop; delays release by one extra 'clk' cycle for safety.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg r2 = 1'b1;

    // Trigger on rising edge of clk OR falling edge of active-low arst_n.
    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            // Asynchronous assertion: immediately force both flip-flops to 1.
            r1 <= 1'b1;
            r2 <= 1'b1;
        end else begin
            // Synchronous release: shift 1'b0 into r1, then into r2 on posedge clk.
            r1 <= 1'b0;
            r2 <= r1;
        end
    end

    // Expose the clean, domain-synchronized active-high reset.
    assign rst = r2;
endmodule




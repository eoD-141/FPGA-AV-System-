// ============================================================================
// sync_2ff.v  --  Two-flip-flop synchronizer for single-bit clock-domain
//                crossings (CDC).
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `#(parameter RESET_VAL = 1'b0)` : Parameterized module header. When you
//       instantiate `sync_2ff`, you can either leave `RESET_VAL` at its default
//       (1'b0) or override it like: `sync_2ff #(.RESET_VAL(1'b1)) u_s (...);`.
//   - `always @(posedge clk)` : Synchronous sequential block—only reacts to a
//       rising edge of `clk`. Because `rst` is NOT in the sensitivity list, `rst`
//       is checked ONLY on `posedge clk` (a synchronous reset).
//
// Why this circuit exists (Handbook Section 3.9):
//   A signal `d` from another clock domain may change right when `s1` samples it,
//   causing `s1` to go metastable. Stage `s2` samples `s1` one full `clk` period
//   later, giving `s1` time to settle to a valid 0 or 1.
//
// Rule:
//   SINGLE BITS ONLY. Never pass a multi-bit bus through parallel `sync_2ff`
//   instances—use `async_fifo` or a toggle handshake for multi-bit values.
// ============================================================================
module sync_2ff #(
    parameter RESET_VAL = 1'b0            // Value forced on s1 and s2 when rst == 1'b1
) (
    input  wire clk,                      // Destination clock domain
    input  wire rst,                      // Synchronous active-high reset in 'clk' domain
    input  wire d,                        // Single-bit signal arriving from another clock domain
    output wire q                         // Synchronized single-bit output in 'clk' domain
);
    // First synchronizer flip-flop: directly faces the foreign clock domain.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg s1 = RESET_VAL;

    // Second synchronizer flip-flop: reduces metastability probability on `q`.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg s2 = RESET_VAL;

    // On each rising edge of `clk`, apply synchronous reset or shift `d -> s1 -> s2`.
    always @(posedge clk) begin
        if (rst) begin
            s1 <= RESET_VAL;
            s2 <= RESET_VAL;
        end else begin
            s1 <= d;
            s2 <= s1;
        end
    end

    // Drive synchronized output `q` from the second flip-flop.
    assign q = s2;
endmodule

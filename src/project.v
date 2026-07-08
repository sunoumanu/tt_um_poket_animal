/*
 * tt_um_poket_animal - a Silicon pet (1x1 tile)
 *
 * Copyright (c) 2026 Vladimir Velikanov
 * SPDX-License-Identifier: Apache-2.0
 *
 * A small creature that lives in the 7-segment display.
 *
 *   - It gets hungrier over time (one hunger tick every 2^N clocks).
 *   - Feed it (ui[0]) and it noms (decimal point lights briefly).
 *   - Feed it when it is already full and it develops indigestion;
 *     three surplus snacks and it gets SICK (shows 'b' for bloated,
 *     decimal point blinks queasily).
 *   - A sick pet recovers after two ticks of rest. Feeding a sick pet
 *     twice kills it. Cause of death: love.
 *   - Ignore it at maximum hunger for two ticks and it starves.
 *   - Death is sticky. The tear (decimal point) is permanent.
 *     Reincarnation is available via rst_n.
 *   - Pet it (ui[1]) and it wiggles happily (all segments flash).
 *   - Both buttons are debounced on-chip (level must be stable ~6.6 ms
 *     at 10 MHz), so bouncy real-world switches deliver one meal per
 *     press instead of stuffing the pet to death.
 *
 * Faces (7-segment, segments a..g = uo[0..6], dp = uo[7]):
 *   content   (hunger 0): a single segment chasing around the ring (playing)
 *   peckish   (hunger 1): '-'  (meh)
 *   hungry    (hunger 2): 'H' blinking slowly
 *   starving  (hunger 3): 'F' blinking fast (FEED ME)
 *   sick               : 'b' steady, dp blinking
 *   dead               : 'd' steady + dp (a single tear)
 *   being petted       : everything flashing (pure joy)
 *
 * Time base (at the recommended 10 MHz clock): metabolism and animation
 * are decoupled so the pet lives at pet speed while its face blinks at
 * human speed.
 *   speed 00: tick ~1.9 h,  frame ~105 ms  -- real pet: feed it at lunch,
 *             it survives the workday; ignore it overnight and it dies
 *   speed 01: tick ~27 s,   frame ~105 ms  -- needy pet (desk toy)
 *   speed 10: tick ~0.42 s, frame ~26 ms   -- full lifecycle live demo
 *   speed 11: tick = 64 clks, frame = 4    -- simulation
 * Metabolism is clock-proportional: halve the clock and it lives twice
 * as long (but blinks twice as slowly).
 *
 * Pinout
 * ------
 *  ui_in[0]  feed       feed button (rising edge = one meal)
 *  ui_in[1]  pet        affection button (rising edge = one pat)
 *  ui_in[3:2] speed     time-base select, see above
 *  ui_in[7:4] unused
 *
 *  uo_out[7:0]          7-segment face {dp, g, f, e, d, c, b, a}
 *
 *  uio[0]    alive
 *  uio[1]    heartbeat  blinks; speeds up as hunger grows; stops when dead
 *  uio[2]    cause      valid when dead: 0 = starved, 1 = overfed
 *  uio[3]    sick
 *  uio[5:4]  hunger
 *  uio[6]    wiggle     petting animation active
 *  uio[7]    tick       one-clk pulse per hunger tick (scope/debug)
 */

`default_nettype none

module tt_um_poket_animal (
    input  wire [7:0] ui_in,    // dedicated inputs
    output wire [7:0] uo_out,   // dedicated outputs
    input  wire [7:0] uio_in,   // bidir: input path (unused)
    output wire [7:0] uio_out,  // bidir: output path
    output wire [7:0] uio_oe,   // bidir: enable (1 = output)
    input  wire       ena,      // always 1 when powered (unused)
    input  wire       clk,
    input  wire       rst_n     // active-low reset
);

  wire [1:0] speed = ui_in[3:2];

  // ------------------------------------------------------------------
  // Buttons: 2FF sync + debounce + rising edge. A new level is accepted
  // only after it has been stable for a whole debounce window, so contact
  // bounce is filtered on both press and release; holding the button
  // still counts as a single press. The window is ~6.6 ms at the
  // recommended 10 MHz clock; at sim speed (2'b11) it shrinks to 2 clocks
  // so the testbench can press quickly.
  // ------------------------------------------------------------------
  localparam [15:0] DB_WIN_HW  = 16'd65535;  // stable for 65536 clks
  localparam [15:0] DB_WIN_SIM = 16'd1;      // stable for 2 clks

  wire [15:0] db_win = (speed == 2'b11) ? DB_WIN_SIM : DB_WIN_HW;

  reg [1:0]  feed_sync, pet_sync;  // 2FF synchronizers
  reg [15:0] feed_cnt, pet_cnt;    // stability counters
  reg [1:0]  feed_db, pet_db;      // [0] debounced level, [1] delayed copy

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      feed_sync <= 2'b00;
      pet_sync  <= 2'b00;
      feed_cnt  <= 16'd0;
      pet_cnt   <= 16'd0;
      feed_db   <= 2'b00;
      pet_db    <= 2'b00;
    end else begin
      feed_sync <= {feed_sync[0], ui_in[0]};
      pet_sync  <= {pet_sync[0],  ui_in[1]};

      if (feed_sync[1] == feed_db[0])
        feed_cnt <= 16'd0;
      else if (feed_cnt == db_win) begin
        feed_db[0] <= feed_sync[1];
        feed_cnt   <= 16'd0;
      end else
        feed_cnt <= feed_cnt + 16'd1;
      feed_db[1] <= feed_db[0];

      if (pet_sync[1] == pet_db[0])
        pet_cnt <= 16'd0;
      else if (pet_cnt == db_win) begin
        pet_db[0] <= pet_sync[1];
        pet_cnt   <= 16'd0;
      end else
        pet_cnt <= pet_cnt + 16'd1;
      pet_db[1] <= pet_db[0];
    end
  end

  wire feed_p = feed_db[0] & ~feed_db[1];
  wire pet_p  = pet_db[0]  & ~pet_db[1];

  // ------------------------------------------------------------------
  // Time base: free-running prescaler; tick and frame pulses fire on
  // the all-ones boundary of a speed-selected width. Metabolism (tick)
  // and animation (frame) are deliberately decoupled so the pet can
  // live for hours while its face still blinks at human speed.
  // ------------------------------------------------------------------
  reg [35:0] pre;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) pre <= 36'd0;
    else        pre <= pre + 36'd1;
  end

  reg tick, frame;
  always @(*) begin
    case (speed)
      2'b00: begin tick = &pre[35:0]; frame = &pre[19:0]; end  // real pet
      2'b01: begin tick = &pre[27:0]; frame = &pre[19:0]; end  // needy pet
      2'b10: begin tick = &pre[21:0]; frame = &pre[17:0]; end  // live demo
      default: begin tick = &pre[5:0]; frame = &pre[1:0]; end  // simulation
    endcase
  end

  // Animation counter advances once per display frame
  reg [3:0] anim;
  reg [2:0] chase;                       // 0..5, one lap of the ring
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      anim  <= 4'd0;
      chase <= 3'd0;
    end else if (frame) begin
      anim  <= anim + 4'd1;
      chase <= (chase == 3'd5) ? 3'd0 : chase + 3'd1;
    end
  end

  // ------------------------------------------------------------------
  // The creature itself
  // ------------------------------------------------------------------
  localparam ST_ALIVE = 2'd0, ST_SICK = 2'd1, ST_DEAD = 2'd2;

  reg [1:0] state;
  reg [1:0] hunger;      // 0 = full, 3 = starving
  reg [1:0] overfeed;    // surplus snacks; 3 = sick
  reg [1:0] starve;      // ticks spent at hunger==3
  reg [1:0] sickfeed;    // meals forced on a sick pet; 2 = dead
  reg [1:0] sick_timer;  // rest ticks remaining
  reg       cause;       // 0 = starved, 1 = overfed

  reg [3:0] wiggle;      // petting animation frames remaining
  reg [2:0] nom;         // dp "nom" frames remaining

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state      <= ST_ALIVE;
      hunger     <= 2'd1;               // wakes up slightly peckish
      overfeed   <= 2'd0;
      starve     <= 2'd0;
      sickfeed   <= 2'd0;
      sick_timer <= 2'd0;
      cause      <= 1'b0;
      wiggle     <= 4'd0;
      nom        <= 3'd0;
    end else begin
      // animation timers run on frames
      if (frame) begin
        if (wiggle != 4'd0) wiggle <= wiggle - 4'd1;
        if (nom    != 3'd0) nom    <= nom - 3'd1;
      end

      case (state)
        // ------------------------------------------------ living
        ST_ALIVE: begin
          if (feed_p) begin
            nom    <= 3'd6;
            starve <= 2'd0;
            if (hunger != 2'd0) begin
              hunger <= hunger - 2'd1;
            end else begin
              // it was already full. it ate anyway.
              overfeed <= overfeed + 2'd1;
              if (overfeed == 2'd2) begin
                state      <= ST_SICK;
                sick_timer <= 2'd2;
                sickfeed   <= 2'd0;
              end
            end
          end else if (tick) begin
            if (hunger != 2'd3) hunger <= hunger + 2'd1;
            else if (starve == 2'd1) begin
              state <= ST_DEAD;         // nobody came
              cause <= 1'b0;
            end else
              starve <= starve + 2'd1;
            if (overfeed != 2'd0) overfeed <= overfeed - 2'd1;
          end
          if (pet_p) wiggle <= 4'd8;
        end

        // ------------------------------------------------ bloated
        ST_SICK: begin
          if (feed_p) begin
            // please stop
            if (sickfeed == 2'd1) begin
              state <= ST_DEAD;
              cause <= 1'b1;            // death by love
            end else
              sickfeed <= sickfeed + 2'd1;
          end else if (tick) begin
            if (sick_timer == 2'd1) begin
              state    <= ST_ALIVE;     // feeling better
              hunger   <= 2'd1;
              overfeed <= 2'd0;
            end else
              sick_timer <= sick_timer - 2'd1;
          end
        end

        // ------------------------------------------------ gone
        default: ;                      // necromancy not supported
      endcase
    end
  end

  wire alive = (state != ST_DEAD);
  wire sick  = (state == ST_SICK);

  // ------------------------------------------------------------------
  // Face renderer  (segments {g,f,e,d,c,b,a}, active high)
  // ------------------------------------------------------------------
  localparam [6:0] FACE_MEH  = 7'h40;   // '-'
  localparam [6:0] FACE_H    = 7'h76;   // 'H'
  localparam [6:0] FACE_F    = 7'h71;   // 'F'
  localparam [6:0] FACE_B    = 7'h7C;   // 'b'  (bloated)
  localparam [6:0] FACE_D    = 7'h5E;   // 'd'
  localparam [6:0] FACE_ALL  = 7'h7F;

  reg [6:0] seg;
  always @(*) begin
    if (state == ST_DEAD)      seg = FACE_D;
    else if (sick)             seg = FACE_B;
    else if (wiggle != 4'd0)   seg = anim[0] ? FACE_ALL : 7'h00;   // joy
    else case (hunger)
      2'd0:    seg = 7'h01 << chase;                               // playing
      2'd1:    seg = FACE_MEH;
      2'd2:    seg = anim[3] ? FACE_H : 7'h00;                     // slow blink
      default: seg = anim[1] ? FACE_F : 7'h00;                     // FEED ME
    endcase
  end

  reg dp;
  always @(*) begin
    if (state == ST_DEAD) dp = 1'b1;            // the tear
    else if (sick)        dp = anim[1];         // queasy
    else                  dp = (nom != 3'd0);   // nom nom
  end

  // Heartbeat speeds up with hunger, stops when dead
  reg hb;
  always @(*) begin
    if (!alive)             hb = 1'b0;
    else if (sick)          hb = anim[1];
    else case (hunger)
      2'd3:    hb = anim[1];
      2'd2:    hb = anim[2];
      default: hb = anim[3];
    endcase
  end

  // ------------------------------------------------------------------
  // Outputs
  // ------------------------------------------------------------------
  assign uo_out = {dp, seg};

  assign uio_out[0]   = alive;
  assign uio_out[1]   = hb;
  assign uio_out[2]   = cause;
  assign uio_out[3]   = sick;
  assign uio_out[5:4] = hunger;
  assign uio_out[6]   = (wiggle != 4'd0);
  assign uio_out[7]   = tick;
  assign uio_oe       = 8'hFF;

  // silence unused-signal lint warnings
  wire _unused = &{ena, uio_in, ui_in[7:4], 1'b0};

endmodule

// SPDX-License-Identifier: GPL-3.0-only
//
// Typed accessors into the generated `constants` blob. Each offset lives once,
// behind a named, typed accessor returning `*const Real`, so no owner reaches the
// blob with a raw `@extern` plus a magic offset and an unchecked pointer
// reinterpretation (the offset-crash class).
//
// The offsets are the generateConstants layout (host + DMCP package 3, which
// share one blob layout; pinned by src/testSuite/tests/elec.txt and the pkg-3
// build). These named accessors are hand-maintained here from
// constantPointers.h.

const std = @import("std");
const types = @import("primitives.zig");
const Real = types.Real;
const Real34 = types.Real34;

/// The generated `constants` blob, read in the 4-byte words its C definition is
/// aligned to (`__attribute__((aligned(4)))` in constantPointers.c).
const constants = @extern([*]const u32, .{ .name = "constants" });

/// The `T` stored at a blob byte offset. Every offset generateConstants emits is
/// a multiple of 4, so the view is word-aligned whether the offset is known at
/// compile time or not.
inline fn blobValue(comptime T: type, offset: u32) *const T {
    comptime std.debug.assert(@sizeOf(T) % 4 == 0);
    std.debug.assert(offset % 4 == 0);
    const words = constants[offset / 4 ..][0 .. @sizeOf(T) / 4];
    return std.mem.bytesAsValue(T, std.mem.sliceAsBytes(words)[0..@sizeOf(T)]);
}

inline fn at(comptime offset: u32) *const Real {
    return blobValue(Real, offset);
}

/// decQuad (Real34) constant at a blob byte offset.
inline fn at34(comptime offset: u32) *const Real34 {
    return blobValue(Real34, offset);
}

/// Runtime-offset blob accessors, for the tables that index the blob.
pub fn cstR(offset: u32) *const Real {
    return blobValue(Real, offset);
}
pub fn cst34(offset: u32) *const Real34 {
    return blobValue(Real34, offset);
}
pub const cstRAligned = cstR;

// --- Seeded for the elec pilot (mathematics/elec.c) ---
pub fn const1on2() *const Real {
    return at(5564);
}
pub fn const3() *const Real {
    return at(12668);
}
pub fn root3on2() *const Real {
    return at(5948);
}
pub fn const1e_37() *const Real {
    return at(5172);
}

// --- math_gd ---
pub fn const39piOn2() *const Real {
    return at(12536);
}
pub fn const39piOn4() *const Real {
    return at(5912);
}
pub fn const__1() *const Real {
    return at(5100);
}
pub fn const_1() *const Real {
    return at(12512);
}
pub fn const_2() *const Real {
    return at(12584);
}
pub fn const_1on2() *const Real {
    return at(5564);
}
pub fn const_10() *const Real {
    return at(12788);
}
pub fn const_360() *const Real {
    return at(13100);
}
pub fn const_400() *const Real {
    return at(13112);
}
pub fn const1071_pi() *const Real {
    return at(22552);
}
pub fn const2139_2pi() *const Real {
    return at(23276);
}
pub fn const__4() *const Real {
    return at(5088);
}
pub fn const_1on4() *const Real {
    return at(5460);
}
pub fn const39_1on3() *const Real {
    return at(5484);
}
pub fn const39_pi() *const Real {
    return at(1848);
}
pub fn const39_piOn2() *const Real {
    return at(12536);
}
pub fn const39_piOn4() *const Real {
    return at(5912);
}
pub fn const39_root2on2() *const Real {
    return at(5876);
}
pub fn const75_2pi() *const Real {
    return at(15880);
}
pub fn const_1e_32() *const Real {
    return at(13468);
}
pub fn const_1e_37() *const Real {
    return at(5172);
}
pub fn const_1e_49() *const Real {
    return at(5160);
}
pub fn const__1Off() *const Real {
    return at(5100);
}
pub fn const_3Off() *const Real {
    return at(12668);
}
pub fn const_0() *const Real {
    return at(1708);
}
pub fn const_1on10() *const Real {
    return at(5364);
}
pub fn const_30() *const Real {
    return at(12860);
}
pub fn const_32() *const Real {
    return at(12968);
}
pub fn const_60() *const Real {
    return at(13040);
}
pub fn const_360000() *const Real {
    return at(13292);
}
pub fn const_100() *const Real {
    return at(15772);
}
pub fn const_3() *const Real {
    return at(12668);
}
pub fn const_4() *const Real {
    return at(12680);
}
pub fn const_5() *const Real {
    return at(12728);
}
pub fn const_6() *const Real {
    return at(12740);
}
pub fn const39_eE() *const Real {
    return at(176);
}
pub fn const_8() *const Real {
    return at(12764);
}
pub fn const_24() *const Real {
    return at(12824);
}
pub fn const_90() *const Real {
    return at(15784);
}
// Angular-mode quadrant bounds (wp34s.c reduceAngleToRange) and the tanh
// saturation threshold (WP34S_Tanh, where |x| > 47 already equals 1 to 39
// digits).
pub fn const_200() *const Real {
    return at(15688);
}
pub fn const_50() *const Real {
    return at(15856);
}
pub fn const_45() *const Real {
    return at(15868);
}
pub fn const_47() *const Real {
    return at(12980);
}
pub fn const75_piOn2() *const Real {
    return at(15712);
}
pub fn const39_gammaEM() *const Real {
    return at(1256);
}
pub fn const39_egamma() *const Real {
    return at(5576);
}
pub fn const_NaN() *const Real {
    return at(812);
}
pub fn const39_2pi() *const Real {
    return at(1812);
}
pub fn const39_ln2piOn2() *const Real {
    return at(5996);
}
pub fn const_12() *const Real {
    return at(12800);
}
pub fn const_1260() *const Real {
    return at(13152);
}
pub fn const_1680() *const Real {
    return at(13164);
}
pub fn const39_root3on2() *const Real {
    return at(5948);
}
pub fn const_9() *const Real {
    return at(12776);
}
pub fn const_54() *const Real {
    return at(12992);
}
pub fn const_2916() *const Real {
    return at(13176);
}
pub fn const_1e_6() *const Real {
    return at(5244);
}
pub fn const_1e_30() *const Real {
    return at(5196);
}
pub fn const_1e_34() *const Real {
    return at(5184);
}
pub fn const_1e_16() *const Real {
    return at(5220);
}
pub fn const39_ln10() *const Real {
    return at(12596);
}
pub fn const_7() *const Real {
    return at(12752);
}
pub fn const_1e_6143() *const Real {
    return at(13600);
}
pub fn const_86400() *const Real {
    return at(13280);
}
pub fn const34_43200() *const Real34 {
    return at34(34016);
}
pub fn const34_86400() *const Real34 {
    return at34(34048);
}
pub fn const34_2() *const Real34 {
    return at34(33568);
}
pub fn const34_28() *const Real34 {
    return at34(33728);
}
pub fn const34_400() *const Real34 {
    return at34(33856);
}
pub fn const34__4712() *const Real34 {
    return at34(33456);
}
pub fn const34_1() *const Real34 {
    return at34(33552);
}
pub fn const34_31() *const Real34 {
    return at34(33744);
}
pub fn const34_12() *const Real34 {
    return at34(33680);
}
pub fn const34_14() *const Real34 {
    return at34(33696);
}
pub fn const34_4800() *const Real34 {
    return at34(33952);
}
pub fn const34_1461() *const Real34 {
    return at34(33904);
}
pub fn const34_4() *const Real34 {
    return at34(33600);
}
pub fn const34_367() *const Real34 {
    return at34(33840);
}
pub fn const34_4900() *const Real34 {
    return at34(33968);
}
pub fn const34_100() *const Real34 {
    return at34(33792);
}
pub fn const34_3() *const Real34 {
    return at34(33584);
}
pub fn const34_9() *const Real34 {
    return at34(33648);
}
pub fn const34_7() *const Real34 {
    return at34(33632);
}
pub fn const34_5001() *const Real34 {
    return at34(33984);
}
pub fn const34_275() *const Real34 {
    return at34(33824);
}
pub fn const34_1729777() *const Real34 {
    return at34(34112);
}
pub fn const34_1401() *const Real34 {
    return at34(33888);
}
pub fn const34_274277() *const Real34 {
    return at34(34080);
}
pub fn const34_146097() *const Real34 {
    return at34(34064);
}
pub fn const34_38() *const Real34 {
    return at34(33760);
}
pub fn const34_153() *const Real34 {
    return at34(33808);
}
pub fn const34_5() *const Real34 {
    return at34(33616);
}
pub fn const34_4716() *const Real34 {
    return at34(33936);
}
pub fn const34_1on2() *const Real34 {
    return at34(33536);
}
pub fn const34_24() *const Real34 {
    return at34(33712);
}
pub fn const34_3600() *const Real34 {
    return at34(33920);
}
pub fn const34_60() *const Real34 {
    return at34(33776);
}
pub fn const34_maxDate() *const Real34 {
    return at34(34144);
}
pub fn const34_maxTime() *const Real34 {
    return at34(34160);
}
pub fn const34_1e6() *const Real34 {
    return at34(34096);
}
pub fn const34_1on10() *const Real34 {
    return at34(33520);
}
pub fn const34_32075() *const Real34 {
    return at34(34000);
}
pub fn const34_65535() *const Real34 {
    return at34(34032);
}
pub fn const_2p32() *const Real {
    return at(13320);
}
pub fn const34_2p32() *const Real34 {
    return at34(34128);
}
pub fn const12321_2pi() *const Real {
    return at(24712);
}
pub fn const_2p64() *const Real {
    return at(13432);
}
pub fn const34_1e_4() *const Real34 {
    return at34(33504);
}
pub fn const_2p63() *const Real {
    return at(13408);
}
pub fn const34_0() *const Real34 {
    return at34(33440);
}
pub fn const_3on2() *const Real {
    return at(12524);
}
pub fn const_9999() *const Real {
    return at(13240);
}
pub fn const39_ln2() *const Real {
    return at(5612);
}
pub fn q16200() *const Real34 {
    return at34(33440);
}
pub fn q16312() *const Real34 {
    return at34(33552);
}
pub fn c1848() *const Real {
    return at(1848);
}
pub fn c1684() *const Real {
    return at(1684);
}
pub fn c1696() *const Real {
    return at(1696);
}
pub fn q16264() *const Real34 {
    return at34(33504);
}
pub fn q16280() *const Real34 {
    return at34(33520);
}
pub fn q16296() *const Real34 {
    return at34(33536);
}
pub fn q16328() *const Real34 {
    return at34(33568);
}
pub fn q16344() *const Real34 {
    return at34(33584);
}
pub fn q16392() *const Real34 {
    return at34(33632);
}
pub fn q16408() *const Real34 {
    return at34(33648);
}
pub fn q16472() *const Real34 {
    return at34(33712);
}
pub fn c1708() *const Real {
    return at(1708);
}
pub fn c4376() *const Real {
    return at(5100);
}
pub fn c4436() *const Real {
    return at(5172);
}
pub fn c4520() *const Real {
    return at(5364);
}
pub fn c4580() *const Real {
    return at(5564);
}
pub fn c4856() *const Real {
    return at(12512);
}
pub fn c7532() *const Real {
    return at(15772);
}
pub fn c812() *const Real {
    return at(812);
}
pub fn q16568() *const Real34 {
    return at34(33808);
}
pub fn c4928() *const Real {
    return at(12584);
}
pub fn c4484() *const Real {
    return at(5220);
}
pub fn c5708() *const Real {
    return at(13468);
}
pub fn c5568() *const Real {
    return at(13340);
}
pub fn c4508() *const Real {
    return at(5244);
}
pub fn c4544() *const Real {
    return at(5484);
}
pub fn c5012() *const Real {
    return at(12668);
}
pub fn c4532() *const Real {
    return at(5460);
}
pub fn c5180() *const Real {
    return at(12848);
}
pub fn c7628() *const Real {
    return at(15868);
}
pub fn c5236() *const Real {
    return at(12980);
}
pub fn c7616() *const Real {
    return at(15856);
}
pub fn c7544() *const Real {
    return at(15784);
}
pub fn c7460() *const Real {
    return at(15700);
}
pub fn c7448() *const Real {
    return at(15688);
}
pub fn c5344() *const Real {
    return at(13088);
}
pub fn c5356() *const Real {
    return at(13100);
}
pub fn c5368() *const Real {
    return at(13112);
}
pub fn c5460() *const Real {
    return at(13204);
}
pub fn c5696() *const Real {
    return at(13456);
}
pub fn c4472() *const Real {
    return at(5208);
}
pub fn c4424() *const Real {
    return at(5160);
}
pub fn c5192() *const Real {
    return at(12936);
}
pub fn c1812() *const Real {
    return at(1812);
}
pub fn c4880() *const Real {
    return at(12536);
}
pub fn c4736() *const Real {
    return at(5912);
}
pub fn c4976() *const Real {
    return at(12632);
}
pub fn c4628() *const Real {
    return at(5612);
}
pub fn c4940() *const Real {
    return at(12596);
}
pub fn c4700() *const Real {
    return at(5876);
}
pub fn c4592() *const Real {
    return at(5576);
}
pub fn c176() *const Real {
    return at(176);
}
pub fn c7388() *const Real {
    return at(15628);
}
pub fn c7472() *const Real {
    return at(15712);
}
pub fn c7556() *const Real {
    return at(15796);
}
pub fn c7700() *const Real {
    return at(16000);
}
pub fn c9932() *const Real {
    return at(22552);
}
pub fn c9208() *const Real {
    return at(21828);
}
pub fn c8484() *const Real {
    return at(21104);
}
pub fn c7760() *const Real {
    return at(20380);
}
/// The incomplete gamma coefficient tables const39_igammaC0_00 .. const39_igammaC7_12:
/// eight tables of 31, 29, 27, 25, 23, 17, 15 and 13 entries, back to back in the
/// blob at REAL_SIZE_IN_BYTES(39) = 36 bytes each, table 0 first. igammaC39(table, k)
/// is entry k of table `table`.
pub fn const39_igammaC0_00() *const Real {
    return at(6032);
}
const igamma_table_start = [8]u32{ 0, 31, 60, 87, 112, 135, 152, 167 };
pub fn igammaC39(table: u32, k: u32) *const Real {
    return cstR(6032 + (igamma_table_start[table] + k) * 36); // const39_igammaC0_00
}
pub fn const75_pi() *const Real {
    return at(15628);
}
pub fn const51_1on3() *const Real {
    return at(5520);
}
pub fn const51_7zeta2SqOn5() *const Real {
    return at(5736);
}
pub fn const51_twoLn2() *const Real {
    return at(5648);
}
pub fn const51_zeta2() *const Real {
    return at(5692);
}
pub fn const75_ln10() *const Real {
    return at(15940);
}
pub fn const75_ln2() *const Real {
    return at(5780);
}
pub fn const75_piOn4() *const Real {
    return at(15796);
}
pub fn const_1000() *const Real {
    return at(13124);
}
pub fn const_3600() *const Real {
    return at(13192);
}
pub fn const_10000() *const Real {
    return at(13256);
}
pub fn const_180() *const Real {
    return at(15700);
}
pub fn const_1e_12() *const Real {
    return at(5232);
}
pub fn const_1e_71() *const Real {
    return at(5148);
}
pub fn const_1e_24() *const Real {
    return at(5208);
}
pub fn const_205() *const Real {
    return at(13088);
}
pub fn const_28() *const Real {
    return at(12836);
}
pub fn const_29() *const Real {
    return at(12848);
}
pub fn const_3on4() *const Real {
    return at(5472);
}
pub fn const__gammaRm1() *const Real {
    return at(12872);
}
pub fn const_gammaR() *const Real {
    return at(12936);
}
pub fn const_gammaRm1() *const Real {
    return at(12904);
}
pub fn const_plusInfinity() *const Real {
    return at(1696);
}
pub fn const75_egamma() *const Real {
    return at(16060);
}
pub fn const39_root2() *const Real {
    return at(5840);
}
pub fn const_1on40000() *const Real {
    return at(13268);
}
pub fn const_273p15() *const Real {
    return at(4196);
}
pub fn const_459p67() *const Real {
    return at(4212);
}
pub fn const_9on5() *const Real {
    return at(12572);
}
pub fn const39_3piOn4() *const Real {
    return at(12632);
}
pub fn const_10p9__1() *const Real {
    return at(13372);
}
pub fn const75_3piOn4() *const Real {
    return at(16000);
}
pub fn const_1e32() *const Real {
    return at(13340);
}
pub fn const75_gammaC00() *const Real {
    return at(13828);
}
/// The first of the 29 Lanczos coefficients const75_gammaC01..29, laid out back
/// to back at REAL_SIZE_IN_BYTES(75) = 60 bytes each; index with gammaC75(k).
pub fn const75_gammaC01() *const Real {
    return at(13888);
}
pub fn gammaC75(k: u32) *const Real {
    return cstR(13888 + k * 60); // const75_gammaC01
}
pub fn c5308() *const Real {
    return at(13052);
}
pub fn c5260() *const Real {
    return at(13004);
}
pub fn c4808() *const Real {
    return at(5984);
}
pub fn c5296() *const Real {
    return at(13040);
}
pub fn c5448() *const Real {
    return at(13192);
}
pub fn c5828() *const Real {
    return at(13588);
}
pub fn c2628() *const Real {
    return at(2636);
}
pub fn c2048() *const Real {
    return at(2048);
}
pub fn c2648() *const Real {
    return at(2656);
}
pub fn q16552() *const Real34 {
    return at34(33792);
}
pub fn q16632() *const Real34 {
    return at34(33872);
}

// --- atan table path (mathematics/wp34s.c WP34S_Atan_table_compute) ---
pub fn const39_1on7() *const Real {
    return at(5412);
}
pub fn const39_1on9() *const Real {
    return at(5376);
}
pub fn const39_1on11() *const Real {
    return at(5328);
}
pub fn const39_1on13() *const Real {
    return at(5292);
}
pub fn const39_1on15() *const Real {
    return at(5256);
}
pub fn const_1on5() *const Real {
    return at(5448);
}
pub fn const39_atan1on10() *const Real {
    return at(32936);
}
pub fn const39_atan2on10() *const Real {
    return at(32972);
}
pub fn const39_atan3on10() *const Real {
    return at(33008);
}
pub fn const39_atan4on10() *const Real {
    return at(33044);
}
pub fn const39_atan5on10() *const Real {
    return at(33080);
}
pub fn const39_atan6on10() *const Real {
    return at(33116);
}
pub fn const39_atan7on10() *const Real {
    return at(33152);
}
pub fn const39_atan8on10() *const Real {
    return at(33188);
}
pub fn const39_atan9on10() *const Real {
    return at(33224);
}
pub fn const39_atanP08() *const Real {
    return at(33260);
}
pub fn const39_atanP09() *const Real {
    return at(33296);
}
pub fn const39_atanP10() *const Real {
    return at(33332);
}
pub fn const39_atanP11() *const Real {
    return at(33368);
}
pub fn const39_atanP12() *const Real {
    return at(33404);
}

// --- the ln/exp factor tables (mathematics/wp34s.c WP34S_LnOrExp) ---
pub fn const39_1onLn10() *const Real {
    return at(20344);
}
pub fn const87_ln10() *const Real {
    return at(20276);
}

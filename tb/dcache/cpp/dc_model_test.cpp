#include "dc_model.hpp"

#include <cstdlib>
#include <iostream>

namespace {

using namespace dcache;

void check(bool passed, const char* expression, int line)
{
    if (!passed) {
        std::cerr << "line " << line << ": " << expression << '\n';
        std::abort();
    }
}

#define CHECK(condition) check((condition), #condition, __LINE__)

constexpr Address a = 0x0048;
constexpr Address b = 0x1048;
constexpr Address c = 0x2048;
constexpr Address d = 0x3048;
constexpr Address e = 0x4048;
constexpr Word initial_a = 0x2222000000000001;
constexpr Word initial_e = 0xaaaba8a9aeafacad;
constexpr Word store_data = 0x1122334455667788;
constexpr Word modified_a = 0x2222000000660088;
constexpr std::size_t set = 1;

Request request(Op op, Address addr, OpId id, Word data = 0, ByteMask mask = 0)
{
    Request req;
    req.op = op;
    req.addr = addr;
    req.op_id = id;
    req.epoch = 9;
    req.wdata = data;
    req.mask = mask;
    return req;
}

void fill_set(Model& model)
{
    auto store = request(Op::Store, a, 1, store_data, 0x05);
    CHECK(model.begin_op(store));
    CHECK(model.bus_plan().size() == 1 && model.bus_plan().front().kind == EventKind::BusFetch);
    CHECK(model.complete_bus());
    CHECK(model.finish_op(1));
    for (const Address addr : {b, c, d}) {
        CHECK(model.begin_op(request(Op::Load, addr, addr)));
        CHECK(model.bus_plan().size() == 1 && model.bus_plan().front().kind == EventKind::BusFetch);
        CHECK(model.complete_bus());
        CHECK(model.finish_op(addr));
    }
    CHECK(model.find_hit_way(a) == 0 && model.shadow_dirty(a));
    CHECK(model.find_invalid_way(set) == -1 && model.plru_victim(set) == 0);
}

void test_dirty_store_miss_and_kill()
{
    Model model;
    CHECK(model.read_mem_word(a) == initial_a);
    CHECK(model.read_mem_line(a).back() == 0x8888000000000007);
    CHECK(model.read_mem_word(e) == initial_e);
    CHECK(model.read_mem_byte(0xab000000000000) == 0x0e);
    CHECK(!model.begin_op(request(Op::Load, a, 0)));
    auto store = request(Op::Store, e, 7, 0xcafebabe01234567, 0x81);
    store.kind = EventKind::CpuComplete;
    CHECK(!model.begin_op(store));
    store.kind = EventKind::CpuRequest;
    fill_set(model);

    CHECK(model.begin_op(store));
    CHECK(!model.begin_op(store) && !model.finish_op(7));
    CHECK(!model.cancel_op(8, 7) && !model.cancel_op(9, 8));
    CHECK(model.cancel_op(9, 7));
    CHECK(!model.pending().valid && model.bus_plan().empty());
    CHECK(model.read_mem_word(a) == initial_a && model.shadow_dirty(a));
    CHECK(model.find_hit_way(e) == -1 && model.plru_victim(set) == 0);

    CHECK(model.begin_op(store));
    CHECK(model.bus_plan().size() == 2);
    CHECK(model.bus_plan()[0].kind == EventKind::BusWriteback);
    CHECK(model.bus_plan()[0].addr == 0x0040 && model.bus_plan()[0].line[1] == modified_a);
    CHECK(model.bus_plan()[1].kind == EventKind::BusFetch && model.bus_plan()[1].addr == 0x4040);
    CHECK(model.pending().expected_data == initial_e);

    CHECK(model.complete_bus());
    CHECK(model.read_mem_word(a) == modified_a && model.shadow_dirty(a));
    CHECK(model.find_hit_way(e) == -1 && !model.cancel_op(9, 7) && !model.finish_op(7));

    CHECK(model.complete_bus());
    CHECK(model.find_hit_way(a) == -1 && model.find_hit_way(e) == 0);
    CHECK(model.shadow_set(set)[0].data[1] == initial_e && !model.shadow_dirty(e));
    CHECK(model.plru(set) == 6);
    CHECK(model.finish_op(7));
    CHECK(model.shadow_set(set)[0].data[1] == 0xcaaba8a9aeafac67 && model.shadow_dirty(e));
    CHECK(model.read_mem_word(e) == initial_e);

    model.reset_state();
    CHECK(model.read_mem_word(a) == modified_a && model.read_mem_word(e) == initial_e);
    CHECK(model.find_invalid_way(set) == 0 && model.plru(set) == 0);
    CHECK(!model.pending().bus_completed && model.pending().epoch == 0);
}

void test_reset_between_acks()
{
    Model model;
    fill_set(model);
    const auto store = request(Op::Store, e, 7, store_data, 0xff);
    CHECK(model.begin_op(store) && model.bus_plan().size() == 2);
    CHECK(model.complete_bus());
    model.reset_state();
    CHECK(!model.finish_op(7) && !model.complete_bus() && !model.cancel_op(9, 7));
    CHECK(model.read_mem_word(a) == modified_a && model.read_mem_word(e) == initial_e);
    CHECK(model.find_hit_way(a) == -1 && model.find_hit_way(e) == -1);
    CHECK(model.begin_op(request(Op::Load, a, 7)) && model.pending().expected_data == modified_a);
    CHECK(model.complete_bus() && model.finish_op(7));
}

void test_flush_and_invalidate()
{
    Model model;
    fill_set(model);
    CHECK(model.begin_op(request(Op::Store, b, 8, 0, 0)));
    CHECK(model.finish_op(8) && model.shadow_dirty(b));
    const auto history = model.plru(set);
    CHECK(model.begin_op(request(Op::FlushAll, 0, 9)));
    CHECK(model.bus_plan().empty() && model.flush_plan().size() == 2);
    CHECK(!model.cancel_op(9, 9) && !model.finish_op(9));
    CHECK(!model.complete_bus() && !model.complete_flush_bus(b));
    CHECK(model.complete_flush_bus(0x1040));
    CHECK(!model.shadow_dirty(b) && model.find_hit_way(b) == 1);
    CHECK(model.shadow_dirty(a) && model.plru(set) == history);
    CHECK(model.complete_flush_bus(0x0040) && model.finish_op(9));
    CHECK(model.read_mem_word(a) == modified_a && model.find_hit_way(a) == 0);

    CHECK(model.begin_op(request(Op::Store, a, 10, 0, 0xff)) && model.finish_op(10));
    auto invalidate = request(Op::InvalidateAll, 0, 11);
    invalidate.invalidate_cancelled = true;
    CHECK(model.begin_op(invalidate) && model.finish_op(11));
    CHECK(model.shadow_dirty(a));
    invalidate.op_id = 12;
    invalidate.invalidate_cancelled = false;
    CHECK(model.begin_op(invalidate) && model.finish_op(12));
    const auto& old = model.shadow_set(set)[0];
    CHECK(!old.valid && old.dirty && old.data[1] == 0);
    CHECK(model.read_mem_word(a) == modified_a && model.plru(set) == 0);
}

void test_cbo()
{
    Model model;
    fill_set(model);
    CHECK(model.begin_op(request(Op::CboClean, a, 8)));
    CHECK(model.bus_plan().size() == 1 && model.complete_bus());
    CHECK(model.shadow_dirty(a) && model.read_mem_word(a) == modified_a);
    CHECK(model.finish_op(8) && !model.shadow_dirty(a) && model.find_hit_way(a) == 0);

    CHECK(model.begin_op(request(Op::CboInval, b, 9)) && model.finish_op(9));
    CHECK(model.find_hit_way(b) == -1);
    CHECK(model.begin_op(request(Op::CboZero, a, 10)));
    CHECK(model.pending().way == 0 && model.pending().lru_way == 1);
    CHECK(model.bus_plan().empty() && model.finish_op(10));
    CHECK(model.shadow_dirty(a) && model.shadow_set(set)[0].data == Line{});
    CHECK(model.plru(set) == 4);
    CHECK(model.begin_op(request(Op::CboFlush, a, 11)));
    CHECK(model.bus_plan().size() == 1 && model.complete_bus());
    CHECK(model.finish_op(11) && model.read_mem_word(a) == 0 && model.find_hit_way(a) == -1);

    for (const Op op : {Op::CboInval, Op::CboClean, Op::CboFlush}) {
        CHECK(model.begin_op(request(op, e, 12)));
        CHECK(!model.pending().hit && model.bus_plan().empty() && model.finish_op(12));
    }
    CHECK(model.begin_op(request(Op::CboZero, e, 13)));
    CHECK(model.bus_plan().empty() && model.finish_op(13) && model.shadow_dirty(e));
    CHECK(model.begin_op(request(Op::CboInval, e, 14)));
    CHECK(model.bus_plan().empty() && model.finish_op(14));
    CHECK(model.find_hit_way(e) == -1 && model.read_mem_word(e) == initial_e);

    Model victim;
    fill_set(victim);
    CHECK(victim.begin_op(request(Op::CboZero, e, 15)));
    CHECK(victim.bus_plan().size() == 1 && victim.bus_plan()[0].kind == EventKind::BusWriteback);
    CHECK(victim.bus_plan()[0].addr == 0x0040 && victim.complete_bus());
    CHECK(victim.find_hit_way(e) == -1 && victim.finish_op(15));
    CHECK(victim.shadow_dirty(e) && victim.shadow_set(set)[0].data == Line{});
}

} // namespace

int main()
{
    test_dirty_store_miss_and_kill();
    test_reset_between_acks();
    test_flush_and_invalidate();
    test_cbo();
    std::cout << "DC_CPP_MODEL_PASS\n";
}

#include "dc_model.hpp"

#include <algorithm>

namespace dcache {
namespace {

constexpr Address kAddressMask = (Address{1} << kAddressBits) - 1;
constexpr Address kTestLineAddr = 0x40;

Address line_addr(Address addr)
{
    return addr & (kAddressMask & ~Address{kLineBytes - 1});
}

std::size_t set_index(Address addr)
{
    return (addr / kLineBytes) % kSets;
}

Address tag_of(Address addr)
{
    return (addr & kAddressMask) / kLineBytes / kSets;
}

std::size_t word_index(Address addr)
{
    return (addr / kWordBytes) % kWordsPerLine;
}

Address shadow_line_addr(std::size_t set_idx, Address tag)
{
    return (tag * kSets + set_idx) * kLineBytes;
}

std::uint8_t initial_byte(Address addr)
{
    if (line_addr(addr) == kTestLineAddr) {
        const Word index = word_index(addr);
        const Word word = ((index + 1) * Word{0x1111} << 48) | index;
        return static_cast<std::uint8_t>(word >> (8 * (addr % kWordBytes)));
    }

    std::uint8_t value = 0xa5;
    for (unsigned shift = 0; shift < kAddressBits; shift += 8)
        value ^= static_cast<std::uint8_t>(addr >> shift);
    return value;
}

bool is_access(Op op)
{
    return op == Op::Load || op == Op::Store;
}

} // namespace

Model::Model() : shadow_(), plru_()
{
}

void Model::reset_state()
{
    for (auto& set : shadow_)
        set.fill(ShadowLine());
    plru_.fill(Plru());
    pending_ = {};
    bus_plan_.clear();
    flush_plan_.clear();
}

bool Model::begin_op(const Request& request)
{
    if (request.kind != EventKind::CpuRequest || request.op_id == 0 ||
        pending_.valid || !bus_plan_.empty() || !flush_plan_.empty())
        return false;

    Pending next;
    next.valid = true;
    next.op_id = request.op_id;
    next.epoch = request.epoch;
    next.op = request.op;
    next.addr = request.addr & kAddressMask;
    next.invalidate_cancelled = request.invalidate_cancelled;

    switch (next.op) {
    case Op::Load:
    case Op::Store:
    case Op::CboInval:
    case Op::CboClean:
    case Op::CboFlush:
    case Op::CboZero:
        plan_line_op(request, next);
        break;
    case Op::FlushAll:
        plan_flush_all();
        break;
    case Op::InvalidateAll:
        break;
    default:
        return false;
    }

    pending_ = next;
    return true;
}

void Model::plan_line_op(const Request& request, Pending& next)
{
    next.set_idx = set_index(next.addr);
    next.tag = tag_of(next.addr);
    next.wdata = request.wdata;
    next.mask = request.mask;

    const int hit_way = find_hit_way(next.addr);
    next.hit = hit_way >= 0;
    if (next.hit)
        next.way = static_cast<std::size_t>(hit_way);

    const bool access = is_access(next.op);
    const bool fetch = access && !next.hit;
    if (next.op == Op::CboZero) {
        // ZERO updates replacement history using the allocation candidate.
        next.lru_way = allocation_way(next.set_idx);
        if (!next.hit)
            next.way = next.lru_way;
    } else if (fetch) {
        next.way = allocation_way(next.set_idx);
    }

    const auto& target = shadow_[next.set_idx][next.way];
    const bool evicts = fetch || (next.op == Op::CboZero && !next.hit);
    const bool cleans = next.hit && (next.op == Op::CboClean || next.op == Op::CboFlush);
    std::vector<BusExpectation> plan;
    if ((evicts || cleans) && target.valid && target.dirty) {
        const Address addr = shadow_line_addr(next.set_idx, target.tag);
        plan.push_back({EventKind::BusWriteback, addr, target.data});
    }

    if (fetch) {
        const Line line = read_mem_line(next.addr);
        plan.push_back({EventKind::BusFetch, line_addr(next.addr), line});
        next.expected_data = line[word_index(next.addr)];
    } else if (access) {
        next.expected_data = target.data[word_index(next.addr)];
    }
    bus_plan_.swap(plan);
}

void Model::plan_flush_all()
{
    std::vector<FlushExpectation> plan;
    for (std::size_t set_idx = 0; set_idx < kSets; ++set_idx) {
        for (std::size_t way = 0; way < kWays; ++way) {
            const auto& entry = shadow_[set_idx][way];
            if (entry.valid && entry.dirty)
                plan.push_back({shadow_line_addr(set_idx, entry.tag), set_idx, way, entry.data});
        }
    }
    flush_plan_.swap(plan);
}

bool Model::complete_bus()
{
    if (!pending_.valid || bus_plan_.empty())
        return false;

    const auto& expected = bus_plan_.front();
    switch (expected.kind) {
    case EventKind::BusFetch:
        if (!is_access(pending_.op) || expected.addr != line_addr(pending_.addr))
            return false;
        shadow_[pending_.set_idx][pending_.way] = {true, false, pending_.tag, expected.line};
        touch(pending_.set_idx, pending_.way);
        break;
    case EventKind::BusWriteback:
        expected_mem_[expected.addr] = expected.line;
        break;
    default:
        return false;
    }
    bus_plan_.erase(bus_plan_.begin());
    pending_.bus_completed = true;
    return true;
}

bool Model::complete_flush_bus(Address addr)
{
    if (!pending_.valid || pending_.op != Op::FlushAll)
        return false;

    addr &= kAddressMask;
    const auto expected = std::find_if(flush_plan_.begin(), flush_plan_.end(),
        [addr](const FlushExpectation& entry) { return entry.addr == addr; });
    if (expected == flush_plan_.end())
        return false;

    expected_mem_[expected->addr] = expected->line;
    shadow_[expected->set_idx][expected->way].dirty = false;
    flush_plan_.erase(expected);
    pending_.bus_completed = true;
    return true;
}

bool Model::cancel_op(Epoch epoch, OpId op_id)
{
    if (!pending_.valid || op_id == 0 || op_id != pending_.op_id ||
        epoch != pending_.epoch || pending_.bus_completed || pending_.op == Op::FlushAll)
        return false;

    pending_.valid = false;
    bus_plan_.clear();
    flush_plan_.clear();
    return true;
}

bool Model::finish_op(OpId op_id)
{
    if (!pending_.valid || op_id == 0 || op_id != pending_.op_id || !bus_plan_.empty())
        return false;

    const auto set_idx = pending_.set_idx;
    const auto way = pending_.way;
    auto& target = shadow_[set_idx][way];
    switch (pending_.op) {
    case Op::Load:
        if (pending_.hit)
            touch(set_idx, way);
        break;
    case Op::Store: {
        if (!target_matches())
            return false;
        auto& word = target.data[word_index(pending_.addr)];
        for (std::size_t byte = 0; byte < kWordBytes; ++byte) {
            if ((pending_.mask & (1u << byte)) != 0) {
                const Word lane = Word{0xff} << (8 * byte);
                word = (word & ~lane) | (pending_.wdata & lane);
            }
        }
        target.dirty = true;
        if (pending_.hit)
            touch(set_idx, way);
        break;
    }
    case Op::FlushAll:
        if (!flush_plan_.empty())
            return false;
        break;
    case Op::InvalidateAll:
        if (!pending_.invalidate_cancelled) {
            for (auto& set : shadow_)
                for (auto& entry : set)
                    entry.valid = false;
            plru_.fill(Plru());
        }
        break;
    case Op::CboInval:
    case Op::CboClean:
    case Op::CboFlush:
        if (pending_.hit) {
            if (!target_matches())
                return false;
            target.valid = pending_.op == Op::CboClean;
            target.dirty = false;
        }
        break;
    case Op::CboZero:
        if (pending_.hit && !target_matches())
            return false;
        target = {true, true, pending_.tag, Line()};
        touch(set_idx, pending_.lru_way);
        break;
    default:
        return false;
    }

    // SV retains these two fields when marking a CPU operation complete.
    Pending finished;
    finished.epoch = pending_.epoch;
    finished.bus_completed = pending_.bus_completed;
    pending_ = finished;
    return true;
}

std::uint8_t Model::read_mem_byte(Address addr) const
{
    const auto line = expected_mem_.find(line_addr(addr));
    if (line == expected_mem_.end())
        return initial_byte(addr);
    return static_cast<std::uint8_t>(line->second[word_index(addr)] >> (8 * (addr % kWordBytes)));
}

Word Model::read_mem_word(Address addr) const
{
    return read_mem_line(addr)[word_index(addr)];
}

Line Model::read_mem_line(Address addr) const
{
    const Address base = line_addr(addr);
    const auto stored = expected_mem_.find(base);
    if (stored != expected_mem_.end())
        return stored->second;

    Line line = Line();
    for (std::size_t byte = 0; byte < kLineBytes; ++byte)
        line[byte / kWordBytes] |= Word{initial_byte(base + byte)} << (8 * (byte % kWordBytes));
    return line;
}

int Model::find_hit_way(Address addr) const
{
    const auto& set = shadow_[set_index(addr)];
    const auto tag = tag_of(addr);
    for (std::size_t way = 0; way < set.size(); ++way) {
        if (set[way].valid && set[way].tag == tag)
            return static_cast<int>(way);
    }
    return -1;
}

bool Model::shadow_dirty(Address addr) const
{
    const int way = find_hit_way(addr);
    return way >= 0 && shadow_[set_index(addr)][static_cast<std::size_t>(way)].dirty;
}

int Model::find_invalid_way(std::size_t set_idx) const
{
    const auto& set = shadow_.at(set_idx);
    for (std::size_t way = 0; way < set.size(); ++way) {
        if (!set[way].valid)
            return static_cast<int>(way);
    }
    return -1;
}

std::size_t Model::allocation_way(std::size_t set_idx) const
{
    const int way = find_invalid_way(set_idx);
    return way >= 0 ? static_cast<std::size_t>(way) : plru_victim(set_idx);
}

std::uint8_t Model::plru(std::size_t set_idx) const
{
    const auto& bits = plru_.at(set_idx);
    return static_cast<std::uint8_t>((bits.root << 2) | (bits.left << 1) | bits.right);
}

std::size_t Model::plru_victim(std::size_t set_idx) const
{
    const auto& bits = plru_.at(set_idx);
    return bits.root ? 2u + bits.right : bits.left;
}

void Model::touch(std::size_t set_idx, std::size_t way)
{
    auto& bits = plru_[set_idx];
    bits.root = way < 2;
    if (bits.root)
        bits.left = way == 0;
    else
        bits.right = way == 2;
}

bool Model::target_matches() const
{
    const auto& target = shadow_[pending_.set_idx][pending_.way];
    return target.valid && target.tag == pending_.tag;
}

} // namespace dcache

#ifndef CVW_DCACHE_DC_MODEL_HPP
#define CVW_DCACHE_DC_MODEL_HPP

#include <array>
#include <cstddef>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace dcache {

// Geometry and enum values mirror dc_cfg_pkg.sv. Inputs represent known bits.
using Address = std::uint64_t;
using Word = std::uint64_t;
using ByteMask = std::uint8_t;
using OpId = std::uint64_t;
using Epoch = std::uint64_t;

constexpr unsigned kAddressBits = 56;
constexpr std::size_t kSets = 64;
constexpr std::size_t kWays = 4;
constexpr std::size_t kLineBytes = 64;
constexpr std::size_t kWordBytes = 8;
constexpr std::size_t kWordsPerLine = kLineBytes / kWordBytes;

// Element zero holds the word at the lowest address. Its low byte is lane zero.
using Line = std::array<Word, kWordsPerLine>;

enum class Op : std::uint8_t {
    Load = 0, Store = 1, FlushAll = 2, CboInval = 3,
    CboClean = 4, CboFlush = 5, CboZero = 6, InvalidateAll = 7,
};

enum class EventKind : std::uint8_t {
    CpuRequest = 0, CpuComplete = 1, BusFetch = 2, BusWriteback = 3,
    BusBeat = 4, BusAck = 5, Reset = 6, CpuKill = 7,
};

struct Request {
    EventKind kind = EventKind::CpuRequest;
    Op op = Op::Load;
    Address addr = 0;
    OpId op_id = 0;
    Epoch epoch = 0;
    Word wdata = 0;
    ByteMask mask = 0;
    bool invalidate_cancelled = false;
};

struct ShadowLine {
    bool valid;
    bool dirty;
    Address tag;
    Line data;
};

struct BusExpectation {
    EventKind kind;
    Address addr;
    Line line;
};

struct FlushExpectation {
    Address addr;
    std::size_t set_idx;
    std::size_t way;
    Line line;
};

struct Pending {
    bool valid = false;
    OpId op_id = 0;
    Epoch epoch = 0;
    bool bus_completed = false;
    Op op = Op::Load;
    Address addr = 0;
    std::size_t set_idx = 0;
    Address tag = 0;
    bool hit = false;
    std::size_t way = 0;
    std::size_t lru_way = 0;
    Word expected_data = 0;
    Word wdata = 0;
    ByteMask mask = 0;
    bool invalidate_cancelled = false;
};

class Model {
public:
    Model();

    // Reset the controller model. Completed writebacks persist in memory.
    void reset_state();
    bool begin_op(const Request& request);

    // The caller matches actual bus events and ACK ownership before calling.
    bool complete_bus();
    bool complete_flush_bus(Address addr);
    // The caller checks the first-action, bus-free kill window.
    bool cancel_op(Epoch epoch, OpId op_id);
    bool finish_op(OpId op_id);

    const Pending& pending() const { return pending_; }
    const std::vector<BusExpectation>& bus_plan() const { return bus_plan_; }
    const std::vector<FlushExpectation>& flush_plan() const { return flush_plan_; }
    const std::array<ShadowLine, kWays>& shadow_set(std::size_t set_idx) const
    {
        return shadow_.at(set_idx);
    }
    std::uint8_t plru(std::size_t set_idx) const;

    std::uint8_t read_mem_byte(Address addr) const;
    Word read_mem_word(Address addr) const;
    Line read_mem_line(Address addr) const;
    int find_hit_way(Address addr) const;
    int find_invalid_way(std::size_t set_idx) const;
    std::size_t plru_victim(std::size_t set_idx) const;
    bool shadow_dirty(Address addr) const;

private:
    struct Plru {
        bool root;
        bool left;
        bool right;
    };

    void plan_line_op(const Request& request, Pending& next);
    void plan_flush_all();
    std::size_t allocation_way(std::size_t set_idx) const;
    void touch(std::size_t set_idx, std::size_t way);
    bool target_matches() const;

    std::array<std::array<ShadowLine, kWays>, kSets> shadow_;
    std::array<Plru, kSets> plru_;
    // Initial bytes are computed on demand. Only completed writebacks are stored.
    std::unordered_map<Address, Line> expected_mem_;
    Pending pending_;
    std::vector<BusExpectation> bus_plan_;
    std::vector<FlushExpectation> flush_plan_;
};

} // namespace dcache

#endif

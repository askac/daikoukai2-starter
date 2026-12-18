// Offline renderer for the YM2203 subset emitted by scenario_music.py.
// Output is mono s16le PCM, or raw FM/SSG float pairs for offline mixing.
#include "ymfm_opn.h"
#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

int main(int argc, char **argv) try {
#ifdef _WIN32
    // stdout carries raw samples. Text mode expands 0x0A to CRLF.
    if (_setmode(_fileno(stdout), _O_BINARY) == -1) throw std::runtime_error("Cannot write binary samples");
#endif
    const bool split = argc == 3 && std::string(argv[2]) == "--split";
    if (argc != 2 && !split) throw std::runtime_error("Expected a VGM path and optional --split");
    std::ifstream file(argv[1], std::ios::binary);
    const std::vector<uint8_t> src(std::istreambuf_iterator<char>{file}, {});
    auto read32 = [&](size_t pos) {
        uint32_t v = 0;
        for (size_t i = 0; i < 4; ++i) v |= uint32_t(src.at(pos + i)) << (8 * i);
        return v;
    };
    const auto clock = read32(0x44);
    const auto length = read32(0x18);
    if (read32(0) != 0x206d6756 || src.size() - 4 != read32(4) ||
        read32(8) != 0x151 || clock != 3993600 || !length)
        throw std::runtime_error("Invalid OPN stream header");

    ymfm::ymfm_interface interface;
    ymfm::ym2203 chip(interface);
    chip.set_fidelity(ymfm::OPN_FIDELITY_MIN);
    chip.reset();
    constexpr unsigned rate = 44100; // VGM wait units
    const auto native_rate = chip.sample_rate(clock);
    unsigned phase = 0;
    std::vector<float> samples;
    double previous = 0, filtered = 0, energy = 0, peak = 0;
    double last_fm = 0, fm = 0;
    const double dc_decay = std::exp(-2 * 3.141592653589793 * 20 / rate);
    size_t pos = 0x34ULL + read32(0x34);
    for (;;) {
        auto cmd = src.at(pos++);
        if (cmd == 0x66) break;
        if (cmd == 0x55) {
            chip.write_address(src.at(pos++));
            chip.write_data(src.at(pos++));
            continue;
        }
        if (cmd != 0x61) throw std::runtime_error("Unsupported VGM command");
        unsigned wait = src.at(pos) | (src.at(pos + 1) << 8);
        pos += 2;
        if (samples.size() + wait > length) throw std::runtime_error("Excess VGM wait");
        while (wait--) {
            phase += native_rate;
            unsigned count = phase / rate;
            phase %= rate;
            double sum = 0, fm_sum = 0;
            for (unsigned i = 0; i < count; ++i) {
                ymfm::ym2203::output_data out;
                chip.generate(&out);
                fm_sum += out.data[0];
                for (auto value : out.data) sum += value;
            }
            // Remove DC from the unipolar square-wave channels.
            double x = sum / count;
            filtered = x - previous + dc_decay * filtered;
            previous = x;
            if (split) {
                fm = fm_sum / count - last_fm + dc_decay * fm;
                last_fm = fm_sum / count;
                float pair[] = {float(fm), float(filtered - fm)};
                std::cout.write(reinterpret_cast<const char *>(pair), sizeof(pair));
            }
            peak = std::max(peak, std::abs(filtered));
            energy += filtered * filtered;
            samples.push_back(filtered);
        }
    }
    if (pos != src.size() || samples.size() != length || peak == 0)
        throw std::runtime_error("Truncated or silent stream");
    if (split) return std::cout ? 0 : 1;
    const double gain = 32767 * std::min(0.85 / peak, 0.1 / std::sqrt(energy / length));
    for (double sample : samples) {
        auto pcm = uint16_t(std::lround(sample * gain));
        std::cout.put(char(pcm & 255)).put(char(pcm >> 8));
    }
    return std::cout ? 0 : 1;
} catch (const std::exception &error) {
    std::cerr << error.what() << '\n';
    return 1;
}

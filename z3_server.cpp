#include <z3.h>

#include <cstdint>
#include <cstdio>
#include <exception>
#include <sstream>
#include <string>

// Protocol (binary, big-endian), the same as that of cvc5-wasm-server:
//   Query loop:
//     1. [4-byte len][options string]   (length=0 means shutdown)
//        Options are separated by spaces, as on the command line of z3:
//          key=value   sets a parameter, e.g., "smt.random_seed=1"
//          -in, -smt2  are skipped, as a query is always SMT-LIB text
//        Anything else is an error.
//     2. [4-byte len][query bytes]
//        Response: [4-byte len][result bytes]
//
// Each query gets a fresh context and only the options that come with it.

static bool read_u32(uint32_t &value) {
    uint8_t buf[4];
    if (fread(buf, 1, 4, stdin) != 4) return false;
    value = ((uint32_t)buf[0] << 24) | ((uint32_t)buf[1] << 16)
          | ((uint32_t)buf[2] << 8)  | (uint32_t)buf[3];
    return true;
}

static bool read_text(std::string &text) {
    uint32_t len;
    if (!read_u32(len)) return false;
    text.assign(len, '\0');
    return fread(&text[0], 1, len, stdin) == len;
}

static void write_text(const std::string &text) {
    uint32_t len = (uint32_t)text.size();
    uint8_t buf[4] = {(uint8_t)(len >> 24), (uint8_t)(len >> 16), (uint8_t)(len >> 8), (uint8_t)len};
    fwrite(buf, 1, 4, stdout);
    fwrite(text.data(), 1, text.size(), stdout);
    fflush(stdout);
}

static std::string last_error;

static void on_error(Z3_context ctx, Z3_error_code code) {
    last_error = ctx ? Z3_get_error_msg(ctx, code) : "invalid context";
}

// Sets the parameters, and returns the first option that is not one.
static std::string set_options(const std::string &options) {
    Z3_global_param_reset_all();
    std::istringstream tokens(options);
    std::string token;
    while (tokens >> token) {
        if (token == "-in" || token == "-smt2") continue;
        size_t eq = token.find('=');
        if (eq == std::string::npos || eq == 0 || token[0] == '-') return token;
        std::string key = token.substr(0, eq);
        Z3_string value;
        // Z3 only warns about a parameter that does not exist.
        if (!Z3_global_param_get(key.c_str(), &value)) return token;
        Z3_global_param_set(key.c_str(), token.substr(eq + 1).c_str());
    }
    return "";
}

static std::string evaluate(const std::string &query) {
    Z3_config config = Z3_mk_config();
    Z3_context ctx = Z3_mk_context(config);
    Z3_del_config(config);
    Z3_set_error_handler(ctx, on_error);
    last_error.clear();
    std::string result;
    try {
        Z3_string output = Z3_eval_smtlib2_string(ctx, query.c_str());
        if (output) result = output;
    } catch (const std::exception &e) {
        // Z3 handles its own exceptions, but not those of the C++ library.
        last_error = e.what();
    }
    // Errors of commands are in the output already.
    if (result.empty() && !last_error.empty()) result = "(error \"" + last_error + "\")\n";
    Z3_del_context(ctx);
    return result;
}

int main() {
    std::string options, query;
    while (read_text(options) && !options.empty() && read_text(query)) {
        std::string unknown = set_options(options);
        write_text(unknown.empty() ? evaluate(query) : "(error \"unknown option " + unknown + "\")\n");
    }
    return 0;
}

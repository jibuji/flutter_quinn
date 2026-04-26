cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_linux)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Rust library - uses rustls (pure Rust TLS), no OpenSSL needed
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release")
set(RUST_LIB_NAME "rust_quinn")

# Check if the Rust library exists
if(NOT EXISTS "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a")
    message(FATAL_ERROR "Rust library not found at ${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a. Run 'cargo build --release' in the rust_quinn directory.")
endif()

add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a"
)

# Plugin library - minimal stub for flutter_rust_bridge v2
add_library(rust_quinn_plugin MODULE
    ./rust_quinn_plugin.cc
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    dl
    pthread
)

set_target_properties(rust_quinn_plugin PROPERTIES
    PREFIX ""
    OUTPUT_NAME "rust_quinn"
)
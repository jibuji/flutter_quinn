cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_windows)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Rust library
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release")
set(RUST_LIB_NAME "rust_quinn")

add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/${RUST_LIB_NAME}.lib"
    IMPORTED_IMPLIB "${RUST_LIB_DIR}/${RUST_LIB_NAME}.lib"
)

# Plugin library
add_library(rust_quinn_plugin MODULE
    ./rust_quinn_plugin.cc
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    ws2_32
    advapi32
    crypt32
    bcrypt
    userenv
    ntdll
)

set_target_properties(rust_quinn_plugin PROPERTIES
    PREFIX ""
    OUTPUT_NAME "rust_quinn"
)
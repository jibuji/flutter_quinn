cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_linux)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Find dependencies
find_package(PkgConfig REQUIRED)
pkg_check_modules(OPENSSL REQUIRED openssl)

# Rust library
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release")
set(RUST_LIB_NAME "rust_quinn")

add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a"
)

# Plugin library
add_library(rust_quinn_plugin MODULE
    ./rust_quinn_plugin.cc
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    ${OPENSSL_LIBRARIES}
    dl
    pthread
)

target_include_directories(rust_quinn_plugin PRIVATE
    ${OPENSSL_INCLUDE_DIRS}
)

set_target_properties(rust_quinn_plugin PROPERTIES
    PREFIX ""
    OUTPUT_NAME "rust_quinn"
)
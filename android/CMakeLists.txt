cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_android)

# Android NDK configuration
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Rust library output
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/${RUST_TARGET}/release")
set(RUST_LIB_NAME "rust_quinn")

# Create imported library for Rust lib
add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a"
)

# Main plugin library
add_library(rust_quinn_plugin SHARED
    ./src/main/jni/rust_quinn_plugin.c
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    log
    android
)

# Include directories
target_include_directories(rust_quinn_plugin PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../src
)
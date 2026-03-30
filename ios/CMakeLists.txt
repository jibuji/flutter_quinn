cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_ios)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# iOS deployment target
set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0")

# Architectures
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64")

# Rust library
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/${CMAKE_SYSTEM_PROCESSOR}-apple-ios/release")
set(RUST_LIB_NAME "rust_quinn")

add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a"
)

# Framework dependencies for Quinn/QUIC
find_library(SECURITY_FRAMEWORK Security REQUIRED)
find_library(COREFOUNDATION_FRAMEWORK CoreFoundation REQUIRED)

# Plugin library
add_library(rust_quinn_plugin STATIC
    ./Classes/rust_quinn_plugin.m
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    ${SECURITY_FRAMEWORK}
    ${COREFOUNDATION_FRAMEWORK}
)
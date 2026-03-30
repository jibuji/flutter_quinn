cmake_minimum_required(VERSION 3.18.1)
project(rust_quinn_macos)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# macOS deployment target
set(CMAKE_OSX_DEPLOYMENT_TARGET "10.14")

# Rust library
set(RUST_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release")
set(RUST_LIB_NAME "rust_quinn")

add_library(${RUST_LIB_NAME} STATIC IMPORTED GLOBAL)
set_target_properties(${RUST_LIB_NAME} PROPERTIES
    IMPORTED_LOCATION "${RUST_LIB_DIR}/lib${RUST_LIB_NAME}.a"
)

# Framework dependencies
find_library(SECURITY_FRAMEWORK Security REQUIRED)
find_library(COREFOUNDATION_FRAMEWORK CoreFoundation REQUIRED)
find_library(FOUNDATION_FRAMEWORK Foundation REQUIRED)

# Plugin library
add_library(rust_quinn_plugin MODULE
    ./Classes/rust_quinn_plugin.mm
)

target_link_libraries(rust_quinn_plugin
    ${RUST_LIB_NAME}
    ${SECURITY_FRAMEWORK}
    ${COREFOUNDATION_FRAMEWORK}
    ${FOUNDATION_FRAMEWORK}
)

set_target_properties(rust_quinn_plugin PROPERTIES
    BUNDLE TRUE
    BUNDLE_EXTENSION "plugin"
    OUTPUT_NAME "rust_quinn"
)
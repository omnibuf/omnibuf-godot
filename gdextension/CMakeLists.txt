cmake_minimum_required(VERSION 3.22)
project(omnibuf_gdextension LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(OMNIBUF_CPP_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/include" CACHE PATH "Path to omnibuf-cpp include directory")
set(OMNIBUF_BIN_OUT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../addons/omnibuf/bin" CACHE PATH "Output directory for GDExtension binary")

add_library(omnibuf_gdextension SHARED
    src/omnibuf_gdextension.cpp
)

target_include_directories(omnibuf_gdextension PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
    "${OMNIBUF_CPP_INCLUDE_DIR}"
)

if(MSVC)
    target_compile_options(omnibuf_gdextension PRIVATE /O2 /W3 /EHsc)
else()
    target_compile_options(omnibuf_gdextension PRIVATE -O3 -fvisibility=hidden -Wall -Wextra)
endif()

if(APPLE)
    set(OMNIBUF_LIB_NAME "libomnibuf_gdextension.macos")
    set(OMNIBUF_LIB_SUFFIX ".dylib")
elseif(WIN32)
    set(OMNIBUF_LIB_NAME "omnibuf_gdextension.windows.x86_64")
    set(OMNIBUF_LIB_SUFFIX ".dll")
else()
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|arm64")
        set(OMNIBUF_LIB_NAME "libomnibuf_gdextension.linux.arm64")
    else()
        set(OMNIBUF_LIB_NAME "libomnibuf_gdextension.linux.x86_64")
    endif()
    set(OMNIBUF_LIB_SUFFIX ".so")
endif()

set_target_properties(omnibuf_gdextension PROPERTIES
    PREFIX ""
    OUTPUT_NAME "${OMNIBUF_LIB_NAME}"
    SUFFIX "${OMNIBUF_LIB_SUFFIX}"
    LIBRARY_OUTPUT_DIRECTORY "${OMNIBUF_BIN_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${OMNIBUF_BIN_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${OMNIBUF_BIN_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY "${OMNIBUF_BIN_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${OMNIBUF_BIN_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${OMNIBUF_BIN_OUT_DIR}"
)

# Minimal VulkanConfig.cmake for KISS.
#
# KISS ships the Vulkan loader (vulkan-loader) and the headers
# (vulkan-headers) as separate packages, and the loader only installs
# VulkanLoaderConfig.cmake. Ladybird and Skia call plain
# find_package(Vulkan), so this config provides the classic variables plus
# the imported targets Vulkan::Vulkan and Vulkan::Headers.

get_filename_component(_vulkan_prefix "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)

find_path(Vulkan_INCLUDE_DIR
    NAMES vulkan/vulkan.h
    HINTS "${_vulkan_prefix}/include"
    NO_DEFAULT_PATH)
if (NOT Vulkan_INCLUDE_DIR)
    find_path(Vulkan_INCLUDE_DIR NAMES vulkan/vulkan.h)
endif ()

find_library(Vulkan_LIBRARY
    NAMES vulkan vulkan-1
    HINTS "${_vulkan_prefix}/lib" "${_vulkan_prefix}/lib64"
    NO_DEFAULT_PATH)
if (NOT Vulkan_LIBRARY)
    find_library(Vulkan_LIBRARY NAMES vulkan vulkan-1)
endif ()

set(Vulkan_VERSION "1.4.365")
set(Vulkan_VERSION_STRING "1.4.365")

if (Vulkan_INCLUDE_DIR AND Vulkan_LIBRARY)
    set(Vulkan_FOUND TRUE)
else ()
    set(Vulkan_FOUND FALSE)
endif ()

set(Vulkan_INCLUDE_DIRS "${Vulkan_INCLUDE_DIR}")
set(Vulkan_LIBRARIES "${Vulkan_LIBRARY}")
if (Vulkan_LIBRARY)
    get_filename_component(Vulkan_LIBRARY_DIRS "${Vulkan_LIBRARY}" DIRECTORY)
endif ()

if (Vulkan_FOUND AND NOT TARGET Vulkan::Vulkan)
    add_library(Vulkan::Vulkan UNKNOWN IMPORTED)
    set_target_properties(Vulkan::Vulkan PROPERTIES
        IMPORTED_LOCATION "${Vulkan_LIBRARY}"
        INTERFACE_INCLUDE_DIRECTORIES "${Vulkan_INCLUDE_DIR}")
endif ()

if (Vulkan_INCLUDE_DIR AND NOT TARGET Vulkan::Headers)
    add_library(Vulkan::Headers INTERFACE IMPORTED)
    set_target_properties(Vulkan::Headers PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${Vulkan_INCLUDE_DIR}")
endif ()

unset(_vulkan_prefix)

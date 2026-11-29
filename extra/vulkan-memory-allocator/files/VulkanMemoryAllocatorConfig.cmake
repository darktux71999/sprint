# Minimal VulkanMemoryAllocator CMake config (header-only) for KISS.
# Provides the targets used by upstream/vcpkg consumers:
#   GPUOpen::VulkanMemoryAllocator
#   VulkanMemoryAllocator::VulkanMemoryAllocator

if (TARGET GPUOpen::VulkanMemoryAllocator)
    set(VulkanMemoryAllocator_FOUND TRUE)
    return()
endif ()

# Locate the header instead of deriving a prefix from this file: KISS is
# usr-merged (/lib -> usr/lib), so relative path math lands on "/".
find_path(VulkanMemoryAllocator_INCLUDE_DIR
    NAMES vulkan/vk_mem_alloc.h
    PATHS /usr/include
    NO_DEFAULT_PATH)
if (NOT VulkanMemoryAllocator_INCLUDE_DIR)
    find_path(VulkanMemoryAllocator_INCLUDE_DIR NAMES vulkan/vk_mem_alloc.h)
endif ()

if (NOT VulkanMemoryAllocator_INCLUDE_DIR)
    set(VulkanMemoryAllocator_FOUND FALSE)
    return()
endif ()

add_library(GPUOpen::VulkanMemoryAllocator INTERFACE IMPORTED)
set_target_properties(GPUOpen::VulkanMemoryAllocator PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "${VulkanMemoryAllocator_INCLUDE_DIR}")

add_library(VulkanMemoryAllocator::VulkanMemoryAllocator INTERFACE IMPORTED)
set_target_properties(VulkanMemoryAllocator::VulkanMemoryAllocator PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "${VulkanMemoryAllocator_INCLUDE_DIR}")

set(VulkanMemoryAllocator_FOUND TRUE)
set(VulkanMemoryAllocator_VERSION "3.5.0")

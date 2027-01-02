#ifndef WITTY_VULKAN_DLOPEN_H
#define WITTY_VULKAN_DLOPEN_H

/*
 * Self-contained MIT-licensed dynamic Vulkan 1.x loader and ABI header.
 *
 * Intentionally avoids including <vulkan/vulkan.h> and avoids linking against
 * libvulkan.so.1 so builds succeed on machines without Vulkan SDK headers and
 * binaries have zero DT_NEEDED dependency on libvulkan.
 */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#if (defined(__linux__) || defined(__FreeBSD__) || defined(__OpenBSD__) || defined(__NetBSD__)) \
	&& !defined(__ANDROID__) && !defined(__EMSCRIPTEN__) && !defined(__vinix__)
#define WITTY_VULKAN_POSIX 1
#include <dlfcn.h>
#else
#define WITTY_VULKAN_POSIX 0
#endif

#define WITTY_VK_MAKE_API_VERSION(variant, major, minor, patch) \
	((((uint32_t)(variant)) << 29) | (((uint32_t)(major)) << 22) | (((uint32_t)(minor)) << 12) | ((uint32_t)(patch)))

#define WITTY_VK_API_VERSION_1_0 WITTY_VK_MAKE_API_VERSION(0, 1, 0, 0)
#define WITTY_VK_API_VERSION_1_1 WITTY_VK_MAKE_API_VERSION(0, 1, 1, 0)

#define WITTY_VK_SUCCESS 0
#define WITTY_VK_TIMEOUT 2
#define WITTY_VK_SUBOPTIMAL_KHR 1000001003
#define WITTY_VK_ERROR_OUT_OF_DATE_KHR (-1000001004)
#define WITTY_VK_ERROR_SURFACE_LOST_KHR (-1000000000)
#define WITTY_VK_ERROR_INCOMPATIBLE_DRIVER (-9)
#define WITTY_VK_ERROR_INITIALIZATION_FAILED (-3)
#define WITTY_VK_ERROR_DEVICE_LOST (-4)

#define WITTY_VK_NULL_HANDLE 0ULL
#define WITTY_VK_MAX_PHYSICAL_DEVICE_NAME_SIZE 256
#define WITTY_VK_UUID_SIZE 16
#define WITTY_VK_MAX_MEMORY_TYPES 32
#define WITTY_VK_MAX_MEMORY_HEAPS 16
#define WITTY_VK_SPIRV_MAGIC 0x07230203U

/* VkStructureType */
#define WITTY_VK_STRUCTURE_TYPE_APPLICATION_INFO 0
#define WITTY_VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO 1
#define WITTY_VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO 2
#define WITTY_VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO 3
#define WITTY_VK_STRUCTURE_TYPE_SUBMIT_INFO 4
#define WITTY_VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO 5
#define WITTY_VK_STRUCTURE_TYPE_FENCE_CREATE_INFO 8
#define WITTY_VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO 9
#define WITTY_VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO 12
#define WITTY_VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO 14
#define WITTY_VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO 15
#define WITTY_VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO 16
#define WITTY_VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO 37
#define WITTY_VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO 38
#define WITTY_VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO 39
#define WITTY_VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO 40
#define WITTY_VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO 42
#define WITTY_VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO 43
#define WITTY_VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER 45
#define WITTY_VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR 1000001000
#define WITTY_VK_STRUCTURE_TYPE_PRESENT_INFO_KHR 1000001001
#define WITTY_VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR 1000004000
#define WITTY_VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR 1000006000

/* VkFormat */
#define WITTY_VK_FORMAT_R8G8B8A8_UNORM 37
#define WITTY_VK_FORMAT_R8G8B8A8_SRGB 43
#define WITTY_VK_FORMAT_B8G8R8A8_UNORM 44
#define WITTY_VK_FORMAT_B8G8R8A8_SRGB 50

/* VkColorSpaceKHR / VkPresentModeKHR */
#define WITTY_VK_COLOR_SPACE_SRGB_NONLINEAR_KHR 0
#define WITTY_VK_PRESENT_MODE_IMMEDIATE_KHR 0
#define WITTY_VK_PRESENT_MODE_MAILBOX_KHR 1
#define WITTY_VK_PRESENT_MODE_FIFO_KHR 2

/* VkPhysicalDeviceType */
#define WITTY_VK_PHYSICAL_DEVICE_TYPE_OTHER 0
#define WITTY_VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU 1
#define WITTY_VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU 2
#define WITTY_VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU 3
#define WITTY_VK_PHYSICAL_DEVICE_TYPE_CPU 4

/* Flags */
#define WITTY_VK_QUEUE_GRAPHICS_BIT 0x00000001U
#define WITTY_VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT 0x00000001U
#define WITTY_VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT 0x00000002U
#define WITTY_VK_MEMORY_PROPERTY_HOST_COHERENT_BIT 0x00000004U
#define WITTY_VK_BUFFER_USAGE_TRANSFER_DST_BIT 0x00000002U
#define WITTY_VK_IMAGE_USAGE_TRANSFER_SRC_BIT 0x00000001U
#define WITTY_VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT 0x00000010U
#define WITTY_VK_IMAGE_ASPECT_COLOR_BIT 0x00000001U
#define WITTY_VK_IMAGE_TYPE_2D 1
#define WITTY_VK_IMAGE_VIEW_TYPE_2D 1
#define WITTY_VK_IMAGE_TILING_OPTIMAL 0
#define WITTY_VK_IMAGE_LAYOUT_UNDEFINED 0
#define WITTY_VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL 2
#define WITTY_VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL 6
#define WITTY_VK_IMAGE_LAYOUT_PRESENT_SRC_KHR 1000001002
#define WITTY_VK_SHARING_MODE_EXCLUSIVE 0
#define WITTY_VK_SHARING_MODE_CONCURRENT 1
#define WITTY_VK_SAMPLE_COUNT_1_BIT 0x00000001U
#define WITTY_VK_ATTACHMENT_LOAD_OP_CLEAR 1
#define WITTY_VK_ATTACHMENT_STORE_OP_STORE 0
#define WITTY_VK_ATTACHMENT_LOAD_OP_DONT_CARE 2
#define WITTY_VK_ATTACHMENT_STORE_OP_DONT_CARE 1
#define WITTY_VK_PIPELINE_BIND_POINT_GRAPHICS 0
#define WITTY_VK_SUBPASS_CONTENTS_INLINE 0
#define WITTY_VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT 0x00000002U
#define WITTY_VK_COMMAND_BUFFER_LEVEL_PRIMARY 0
#define WITTY_VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT 0x00000001U
#define WITTY_VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT 0x00000100U
#define WITTY_VK_ACCESS_TRANSFER_READ_BIT 0x00000800U
#define WITTY_VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT 0x00000400U
#define WITTY_VK_PIPELINE_STAGE_TRANSFER_BIT 0x00001000U
#define WITTY_VK_QUEUE_FAMILY_IGNORED (~0U)
#define WITTY_VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR 0x00000001U
#define WITTY_VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR 0x00000002U
#define WITTY_VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR 0x00000001U
#define WITTY_VK_COMPONENT_SWIZZLE_IDENTITY 0

typedef uint32_t WittyVkBool32;
typedef uint32_t WittyVkFlags;
typedef uint64_t WittyVkDeviceSize;
typedef int32_t WittyVkResult;

typedef struct WittyVkInstance_T *WittyVkInstance;
typedef struct WittyVkPhysicalDevice_T *WittyVkPhysicalDevice;
typedef struct WittyVkDevice_T *WittyVkDevice;
typedef struct WittyVkQueue_T *WittyVkQueue;
typedef struct WittyVkCommandBuffer_T *WittyVkCommandBuffer;

typedef uint64_t WittyVkSurfaceKHR;
typedef uint64_t WittyVkSwapchainKHR;
typedef uint64_t WittyVkDeviceMemory;
typedef uint64_t WittyVkBuffer;
typedef uint64_t WittyVkImage;
typedef uint64_t WittyVkImageView;
typedef uint64_t WittyVkShaderModule;
typedef uint64_t WittyVkRenderPass;
typedef uint64_t WittyVkFramebuffer;
typedef uint64_t WittyVkCommandPool;
typedef uint64_t WittyVkFence;
typedef uint64_t WittyVkSemaphore;

typedef void (*WittyVkVoidFunction)(void);

typedef struct WittyVkExtent2D {
	uint32_t width;
	uint32_t height;
} WittyVkExtent2D;

typedef struct WittyVkExtent3D {
	uint32_t width;
	uint32_t height;
	uint32_t depth;
} WittyVkExtent3D;

typedef struct WittyVkOffset2D {
	int32_t x;
	int32_t y;
} WittyVkOffset2D;

typedef struct WittyVkOffset3D {
	int32_t x;
	int32_t y;
	int32_t z;
} WittyVkOffset3D;

typedef struct WittyVkRect2D {
	WittyVkOffset2D offset;
	WittyVkExtent2D extent;
} WittyVkRect2D;

typedef struct WittyVkApplicationInfo {
	int32_t sType;
	const void *pNext;
	const char *pApplicationName;
	uint32_t applicationVersion;
	const char *pEngineName;
	uint32_t engineVersion;
	uint32_t apiVersion;
} WittyVkApplicationInfo;

typedef struct WittyVkInstanceCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	const WittyVkApplicationInfo *pApplicationInfo;
	uint32_t enabledLayerCount;
	const char *const *ppEnabledLayerNames;
	uint32_t enabledExtensionCount;
	const char *const *ppEnabledExtensionNames;
} WittyVkInstanceCreateInfo;

typedef struct WittyVkPhysicalDeviceProperties {
	uint32_t apiVersion;
	uint32_t driverVersion;
	uint32_t vendorID;
	uint32_t deviceID;
	uint32_t deviceType;
	char deviceName[WITTY_VK_MAX_PHYSICAL_DEVICE_NAME_SIZE];
	uint8_t pipelineCacheUUID[WITTY_VK_UUID_SIZE];
	/* Defensive padding covering VkPhysicalDeviceLimits + SparseProperties. */
	uint8_t reserved[1024];
} WittyVkPhysicalDeviceProperties;

typedef struct WittyVkQueueFamilyProperties {
	WittyVkFlags queueFlags;
	uint32_t queueCount;
	uint32_t timestampValidBits;
	WittyVkExtent3D minImageTransferGranularity;
} WittyVkQueueFamilyProperties;

typedef struct WittyVkMemoryType {
	WittyVkFlags propertyFlags;
	uint32_t heapIndex;
} WittyVkMemoryType;

typedef struct WittyVkMemoryHeap {
	WittyVkDeviceSize size;
	WittyVkFlags flags;
} WittyVkMemoryHeap;

typedef struct WittyVkPhysicalDeviceMemoryProperties {
	uint32_t memoryTypeCount;
	WittyVkMemoryType memoryTypes[WITTY_VK_MAX_MEMORY_TYPES];
	uint32_t memoryHeapCount;
	WittyVkMemoryHeap memoryHeaps[WITTY_VK_MAX_MEMORY_HEAPS];
} WittyVkPhysicalDeviceMemoryProperties;

typedef struct WittyVkDeviceQueueCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	uint32_t queueFamilyIndex;
	uint32_t queueCount;
	const float *pQueuePriorities;
} WittyVkDeviceQueueCreateInfo;

typedef struct WittyVkDeviceCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	uint32_t queueCreateInfoCount;
	const WittyVkDeviceQueueCreateInfo *pQueueCreateInfos;
	uint32_t enabledLayerCount;
	const char *const *ppEnabledLayerNames;
	uint32_t enabledExtensionCount;
	const char *const *ppEnabledExtensionNames;
	const void *pEnabledFeatures;
} WittyVkDeviceCreateInfo;

typedef struct WittyVkCommandPoolCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	uint32_t queueFamilyIndex;
} WittyVkCommandPoolCreateInfo;

typedef struct WittyVkCommandBufferAllocateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkCommandPool commandPool;
	int32_t level;
	uint32_t commandBufferCount;
} WittyVkCommandBufferAllocateInfo;

typedef struct WittyVkCommandBufferBeginInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	const void *pInheritanceInfo;
} WittyVkCommandBufferBeginInfo;

typedef struct WittyVkFenceCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
} WittyVkFenceCreateInfo;

typedef struct WittyVkSemaphoreCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
} WittyVkSemaphoreCreateInfo;

typedef struct WittyVkSubmitInfo {
	int32_t sType;
	const void *pNext;
	uint32_t waitSemaphoreCount;
	const WittyVkSemaphore *pWaitSemaphores;
	const WittyVkFlags *pWaitDstStageMask;
	uint32_t commandBufferCount;
	const WittyVkCommandBuffer *pCommandBuffers;
	uint32_t signalSemaphoreCount;
	const WittyVkSemaphore *pSignalSemaphores;
} WittyVkSubmitInfo;

typedef struct WittyVkBufferCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	WittyVkDeviceSize size;
	WittyVkFlags usage;
	int32_t sharingMode;
	uint32_t queueFamilyIndexCount;
	const uint32_t *pQueueFamilyIndices;
} WittyVkBufferCreateInfo;

typedef struct WittyVkImageCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	int32_t imageType;
	int32_t format;
	WittyVkExtent3D extent;
	uint32_t mipLevels;
	uint32_t arrayLayers;
	int32_t samples;
	int32_t tiling;
	WittyVkFlags usage;
	int32_t sharingMode;
	uint32_t queueFamilyIndexCount;
	const uint32_t *pQueueFamilyIndices;
	int32_t initialLayout;
} WittyVkImageCreateInfo;

typedef struct WittyVkMemoryRequirements {
	WittyVkDeviceSize size;
	WittyVkDeviceSize alignment;
	uint32_t memoryTypeBits;
} WittyVkMemoryRequirements;

typedef struct WittyVkMemoryAllocateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkDeviceSize allocationSize;
	uint32_t memoryTypeIndex;
} WittyVkMemoryAllocateInfo;

typedef struct WittyVkComponentMapping {
	int32_t r;
	int32_t g;
	int32_t b;
	int32_t a;
} WittyVkComponentMapping;

typedef struct WittyVkImageSubresourceRange {
	WittyVkFlags aspectMask;
	uint32_t baseMipLevel;
	uint32_t levelCount;
	uint32_t baseArrayLayer;
	uint32_t layerCount;
} WittyVkImageSubresourceRange;

typedef struct WittyVkImageSubresourceLayers {
	WittyVkFlags aspectMask;
	uint32_t mipLevel;
	uint32_t baseArrayLayer;
	uint32_t layerCount;
} WittyVkImageSubresourceLayers;

typedef struct WittyVkImageViewCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	WittyVkImage image;
	int32_t viewType;
	int32_t format;
	WittyVkComponentMapping components;
	WittyVkImageSubresourceRange subresourceRange;
} WittyVkImageViewCreateInfo;

typedef struct WittyVkShaderModuleCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	size_t codeSize;
	const uint32_t *pCode;
} WittyVkShaderModuleCreateInfo;

typedef struct WittyVkAttachmentDescription {
	WittyVkFlags flags;
	int32_t format;
	int32_t samples;
	int32_t loadOp;
	int32_t storeOp;
	int32_t stencilLoadOp;
	int32_t stencilStoreOp;
	int32_t initialLayout;
	int32_t finalLayout;
} WittyVkAttachmentDescription;

typedef struct WittyVkAttachmentReference {
	uint32_t attachment;
	int32_t layout;
} WittyVkAttachmentReference;

typedef struct WittyVkSubpassDescription {
	WittyVkFlags flags;
	int32_t pipelineBindPoint;
	uint32_t inputAttachmentCount;
	const WittyVkAttachmentReference *pInputAttachments;
	uint32_t colorAttachmentCount;
	const WittyVkAttachmentReference *pColorAttachments;
	const WittyVkAttachmentReference *pResolveAttachments;
	const WittyVkAttachmentReference *pDepthStencilAttachment;
	uint32_t preserveAttachmentCount;
	const uint32_t *pPreserveAttachments;
} WittyVkSubpassDescription;

typedef struct WittyVkRenderPassCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	uint32_t attachmentCount;
	const WittyVkAttachmentDescription *pAttachments;
	uint32_t subpassCount;
	const WittyVkSubpassDescription *pSubpasses;
	uint32_t dependencyCount;
	const void *pDependencies;
} WittyVkRenderPassCreateInfo;

typedef struct WittyVkFramebufferCreateInfo {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	WittyVkRenderPass renderPass;
	uint32_t attachmentCount;
	const WittyVkImageView *pAttachments;
	uint32_t width;
	uint32_t height;
	uint32_t layers;
} WittyVkFramebufferCreateInfo;

typedef union WittyVkClearColorValue {
	float float32[4];
	int32_t int32[4];
	uint32_t uint32[4];
} WittyVkClearColorValue;

typedef struct WittyVkRenderPassBeginInfo {
	int32_t sType;
	const void *pNext;
	WittyVkRenderPass renderPass;
	WittyVkFramebuffer framebuffer;
	WittyVkRect2D renderArea;
	uint32_t clearValueCount;
	const WittyVkClearColorValue *pClearValues;
} WittyVkRenderPassBeginInfo;

typedef struct WittyVkImageMemoryBarrier {
	int32_t sType;
	const void *pNext;
	WittyVkFlags srcAccessMask;
	WittyVkFlags dstAccessMask;
	int32_t oldLayout;
	int32_t newLayout;
	uint32_t srcQueueFamilyIndex;
	uint32_t dstQueueFamilyIndex;
	WittyVkImage image;
	WittyVkImageSubresourceRange subresourceRange;
} WittyVkImageMemoryBarrier;

typedef struct WittyVkBufferImageCopy {
	WittyVkDeviceSize bufferOffset;
	uint32_t bufferRowLength;
	uint32_t bufferImageHeight;
	WittyVkImageSubresourceLayers imageSubresource;
	WittyVkOffset3D imageOffset;
	WittyVkExtent3D imageExtent;
} WittyVkBufferImageCopy;

typedef struct WittyVkSurfaceCapabilitiesKHR {
	uint32_t minImageCount;
	uint32_t maxImageCount;
	WittyVkExtent2D currentExtent;
	WittyVkExtent2D minImageExtent;
	WittyVkExtent2D maxImageExtent;
	uint32_t maxImageArrayLayers;
	WittyVkFlags supportedTransforms;
	WittyVkFlags currentTransform;
	WittyVkFlags supportedCompositeAlpha;
	WittyVkFlags supportedUsageFlags;
} WittyVkSurfaceCapabilitiesKHR;

typedef struct WittyVkSurfaceFormatKHR {
	int32_t format;
	int32_t colorSpace;
} WittyVkSurfaceFormatKHR;

typedef struct WittyVkWaylandSurfaceCreateInfoKHR {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	void *display;
	void *surface;
} WittyVkWaylandSurfaceCreateInfoKHR;

typedef struct WittyVkXlibSurfaceCreateInfoKHR {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	void *dpy;
	unsigned long window;
} WittyVkXlibSurfaceCreateInfoKHR;

typedef struct WittyVkSwapchainCreateInfoKHR {
	int32_t sType;
	const void *pNext;
	WittyVkFlags flags;
	WittyVkSurfaceKHR surface;
	uint32_t minImageCount;
	int32_t imageFormat;
	int32_t imageColorSpace;
	WittyVkExtent2D imageExtent;
	uint32_t imageArrayLayers;
	WittyVkFlags imageUsage;
	int32_t imageSharingMode;
	uint32_t queueFamilyIndexCount;
	const uint32_t *pQueueFamilyIndices;
	WittyVkFlags preTransform;
	WittyVkFlags compositeAlpha;
	int32_t presentMode;
	WittyVkBool32 clipped;
	WittyVkSwapchainKHR oldSwapchain;
} WittyVkSwapchainCreateInfoKHR;

typedef struct WittyVkPresentInfoKHR {
	int32_t sType;
	const void *pNext;
	uint32_t waitSemaphoreCount;
	const WittyVkSemaphore *pWaitSemaphores;
	uint32_t swapchainCount;
	const WittyVkSwapchainKHR *pSwapchains;
	const uint32_t *pImageIndices;
	WittyVkResult *pResults;
} WittyVkPresentInfoKHR;

/* Function pointer types */
typedef WittyVkVoidFunction (*WittyPFN_vkGetInstanceProcAddr)(WittyVkInstance, const char *);
typedef WittyVkVoidFunction (*WittyPFN_vkGetDeviceProcAddr)(WittyVkDevice, const char *);
typedef WittyVkResult (*WittyPFN_vkCreateInstance)(const WittyVkInstanceCreateInfo *, const void *, WittyVkInstance *);
typedef void (*WittyPFN_vkDestroyInstance)(WittyVkInstance, const void *);
typedef WittyVkResult (*WittyPFN_vkEnumeratePhysicalDevices)(WittyVkInstance, uint32_t *, WittyVkPhysicalDevice *);
typedef void (*WittyPFN_vkGetPhysicalDeviceProperties)(WittyVkPhysicalDevice, WittyVkPhysicalDeviceProperties *);
typedef void (*WittyPFN_vkGetPhysicalDeviceQueueFamilyProperties)(WittyVkPhysicalDevice, uint32_t *, WittyVkQueueFamilyProperties *);
typedef void (*WittyPFN_vkGetPhysicalDeviceMemoryProperties)(WittyVkPhysicalDevice, WittyVkPhysicalDeviceMemoryProperties *);
typedef WittyVkResult (*WittyPFN_vkCreateDevice)(WittyVkPhysicalDevice, const WittyVkDeviceCreateInfo *, const void *, WittyVkDevice *);
typedef void (*WittyPFN_vkDestroyDevice)(WittyVkDevice, const void *);
typedef void (*WittyPFN_vkGetDeviceQueue)(WittyVkDevice, uint32_t, uint32_t, WittyVkQueue *);
typedef WittyVkResult (*WittyPFN_vkDeviceWaitIdle)(WittyVkDevice);
typedef WittyVkResult (*WittyPFN_vkCreateCommandPool)(WittyVkDevice, const WittyVkCommandPoolCreateInfo *, const void *, WittyVkCommandPool *);
typedef void (*WittyPFN_vkDestroyCommandPool)(WittyVkDevice, WittyVkCommandPool, const void *);
typedef WittyVkResult (*WittyPFN_vkAllocateCommandBuffers)(WittyVkDevice, const WittyVkCommandBufferAllocateInfo *, WittyVkCommandBuffer *);
typedef WittyVkResult (*WittyPFN_vkBeginCommandBuffer)(WittyVkCommandBuffer, const WittyVkCommandBufferBeginInfo *);
typedef WittyVkResult (*WittyPFN_vkEndCommandBuffer)(WittyVkCommandBuffer);
typedef WittyVkResult (*WittyPFN_vkResetCommandBuffer)(WittyVkCommandBuffer, WittyVkFlags);
typedef WittyVkResult (*WittyPFN_vkQueueSubmit)(WittyVkQueue, uint32_t, const WittyVkSubmitInfo *, WittyVkFence);
typedef WittyVkResult (*WittyPFN_vkCreateFence)(WittyVkDevice, const WittyVkFenceCreateInfo *, const void *, WittyVkFence *);
typedef void (*WittyPFN_vkDestroyFence)(WittyVkDevice, WittyVkFence, const void *);
typedef WittyVkResult (*WittyPFN_vkWaitForFences)(WittyVkDevice, uint32_t, const WittyVkFence *, WittyVkBool32, uint64_t);
typedef WittyVkResult (*WittyPFN_vkResetFences)(WittyVkDevice, uint32_t, const WittyVkFence *);
typedef WittyVkResult (*WittyPFN_vkCreateBuffer)(WittyVkDevice, const WittyVkBufferCreateInfo *, const void *, WittyVkBuffer *);
typedef void (*WittyPFN_vkDestroyBuffer)(WittyVkDevice, WittyVkBuffer, const void *);
typedef void (*WittyPFN_vkGetBufferMemoryRequirements)(WittyVkDevice, WittyVkBuffer, WittyVkMemoryRequirements *);
typedef WittyVkResult (*WittyPFN_vkCreateImage)(WittyVkDevice, const WittyVkImageCreateInfo *, const void *, WittyVkImage *);
typedef void (*WittyPFN_vkDestroyImage)(WittyVkDevice, WittyVkImage, const void *);
typedef void (*WittyPFN_vkGetImageMemoryRequirements)(WittyVkDevice, WittyVkImage, WittyVkMemoryRequirements *);
typedef WittyVkResult (*WittyPFN_vkAllocateMemory)(WittyVkDevice, const WittyVkMemoryAllocateInfo *, const void *, WittyVkDeviceMemory *);
typedef void (*WittyPFN_vkFreeMemory)(WittyVkDevice, WittyVkDeviceMemory, const void *);
typedef WittyVkResult (*WittyPFN_vkBindBufferMemory)(WittyVkDevice, WittyVkBuffer, WittyVkDeviceMemory, WittyVkDeviceSize);
typedef WittyVkResult (*WittyPFN_vkBindImageMemory)(WittyVkDevice, WittyVkImage, WittyVkDeviceMemory, WittyVkDeviceSize);
typedef WittyVkResult (*WittyPFN_vkMapMemory)(WittyVkDevice, WittyVkDeviceMemory, WittyVkDeviceSize, WittyVkDeviceSize, WittyVkFlags, void **);
typedef void (*WittyPFN_vkUnmapMemory)(WittyVkDevice, WittyVkDeviceMemory);
typedef WittyVkResult (*WittyPFN_vkCreateImageView)(WittyVkDevice, const WittyVkImageViewCreateInfo *, const void *, WittyVkImageView *);
typedef void (*WittyPFN_vkDestroyImageView)(WittyVkDevice, WittyVkImageView, const void *);
typedef WittyVkResult (*WittyPFN_vkCreateShaderModule)(WittyVkDevice, const WittyVkShaderModuleCreateInfo *, const void *, WittyVkShaderModule *);
typedef void (*WittyPFN_vkDestroyShaderModule)(WittyVkDevice, WittyVkShaderModule, const void *);
typedef WittyVkResult (*WittyPFN_vkCreateRenderPass)(WittyVkDevice, const WittyVkRenderPassCreateInfo *, const void *, WittyVkRenderPass *);
typedef void (*WittyPFN_vkDestroyRenderPass)(WittyVkDevice, WittyVkRenderPass, const void *);
typedef WittyVkResult (*WittyPFN_vkCreateFramebuffer)(WittyVkDevice, const WittyVkFramebufferCreateInfo *, const void *, WittyVkFramebuffer *);
typedef void (*WittyPFN_vkDestroyFramebuffer)(WittyVkDevice, WittyVkFramebuffer, const void *);
typedef void (*WittyPFN_vkCmdBeginRenderPass)(WittyVkCommandBuffer, const WittyVkRenderPassBeginInfo *, int32_t);
typedef void (*WittyPFN_vkCmdEndRenderPass)(WittyVkCommandBuffer);
typedef void (*WittyPFN_vkCmdPipelineBarrier)(WittyVkCommandBuffer, WittyVkFlags, WittyVkFlags, WittyVkFlags, uint32_t, const void *, uint32_t, const void *, uint32_t, const WittyVkImageMemoryBarrier *);
typedef void (*WittyPFN_vkCmdCopyImageToBuffer)(WittyVkCommandBuffer, WittyVkImage, int32_t, WittyVkBuffer, uint32_t, const WittyVkBufferImageCopy *);
typedef void (*WittyPFN_vkDestroySurfaceKHR)(WittyVkInstance, WittyVkSurfaceKHR, const void *);
typedef WittyVkResult (*WittyPFN_vkCreateWaylandSurfaceKHR)(WittyVkInstance, const WittyVkWaylandSurfaceCreateInfoKHR *, const void *, WittyVkSurfaceKHR *);
typedef WittyVkResult (*WittyPFN_vkCreateXlibSurfaceKHR)(WittyVkInstance, const WittyVkXlibSurfaceCreateInfoKHR *, const void *, WittyVkSurfaceKHR *);
typedef WittyVkResult (*WittyPFN_vkCreateSwapchainKHR)(WittyVkDevice, const WittyVkSwapchainCreateInfoKHR *, const void *, WittyVkSwapchainKHR *);
typedef void (*WittyPFN_vkDestroySwapchainKHR)(WittyVkDevice, WittyVkSwapchainKHR, const void *);
typedef WittyVkResult (*WittyPFN_vkAcquireNextImageKHR)(WittyVkDevice, WittyVkSwapchainKHR, uint64_t, WittyVkSemaphore, WittyVkFence, uint32_t *);
typedef WittyVkResult (*WittyPFN_vkQueuePresentKHR)(WittyVkQueue, const WittyVkPresentInfoKHR *);

typedef struct WittyVkContext {
	void *lib_handle;
	bool loaded;
	bool initialized;

	WittyVkInstance instance;
	WittyVkPhysicalDevice physical_device;
	WittyVkDevice device;
	WittyVkQueue graphics_queue;
	uint32_t graphics_family;
	WittyVkCommandPool command_pool;
	WittyVkCommandBuffer command_buffer;
	WittyVkFence submit_fence;

	WittyVkPhysicalDeviceMemoryProperties mem_props;
	uint32_t api_version;
	uint32_t vendor_id;
	uint32_t device_id;
	uint32_t device_type;
	char device_name[WITTY_VK_MAX_PHYSICAL_DEVICE_NAME_SIZE];

	/* Cached offscreen render target + host-visible staging readback buffer. */
	WittyVkImage offscreen_image;
	WittyVkDeviceMemory offscreen_memory;
	WittyVkImageView offscreen_view;
	WittyVkRenderPass offscreen_render_pass;
	WittyVkFramebuffer offscreen_framebuffer;
	WittyVkBuffer staging_buffer;
	WittyVkDeviceMemory staging_memory;
	uint32_t offscreen_width;
	uint32_t offscreen_height;
	uint64_t allocated_bytes;
	uint64_t reclaimed_bytes;

	/* Optional surface / swapchain handles. */
	WittyVkSurfaceKHR surface;
	WittyVkSwapchainKHR swapchain;

	/* Function pointers resolved via vkGetInstanceProcAddr / vkGetDeviceProcAddr. */
	WittyPFN_vkGetInstanceProcAddr pfn_get_instance_proc_addr;
	WittyPFN_vkGetDeviceProcAddr pfn_get_device_proc_addr;
	WittyPFN_vkCreateInstance pfn_create_instance;
	WittyPFN_vkDestroyInstance pfn_destroy_instance;
	WittyPFN_vkEnumeratePhysicalDevices pfn_enum_phys_devices;
	WittyPFN_vkGetPhysicalDeviceProperties pfn_get_phys_props;
	WittyPFN_vkGetPhysicalDeviceQueueFamilyProperties pfn_get_queue_family_props;
	WittyPFN_vkGetPhysicalDeviceMemoryProperties pfn_get_mem_props;
	WittyPFN_vkCreateDevice pfn_create_device;
	WittyPFN_vkDestroyDevice pfn_destroy_device;
	WittyPFN_vkGetDeviceQueue pfn_get_device_queue;
	WittyPFN_vkDeviceWaitIdle pfn_device_wait_idle;
	WittyPFN_vkCreateCommandPool pfn_create_command_pool;
	WittyPFN_vkDestroyCommandPool pfn_destroy_command_pool;
	WittyPFN_vkAllocateCommandBuffers pfn_alloc_cmd_buffers;
	WittyPFN_vkBeginCommandBuffer pfn_begin_cmd_buffer;
	WittyPFN_vkEndCommandBuffer pfn_end_cmd_buffer;
	WittyPFN_vkResetCommandBuffer pfn_reset_cmd_buffer;
	WittyPFN_vkQueueSubmit pfn_queue_submit;
	WittyPFN_vkCreateFence pfn_create_fence;
	WittyPFN_vkDestroyFence pfn_destroy_fence;
	WittyPFN_vkWaitForFences pfn_wait_for_fences;
	WittyPFN_vkResetFences pfn_reset_fences;
	WittyPFN_vkCreateBuffer pfn_create_buffer;
	WittyPFN_vkDestroyBuffer pfn_destroy_buffer;
	WittyPFN_vkGetBufferMemoryRequirements pfn_get_buf_mem_reqs;
	WittyPFN_vkCreateImage pfn_create_image;
	WittyPFN_vkDestroyImage pfn_destroy_image;
	WittyPFN_vkGetImageMemoryRequirements pfn_get_img_mem_reqs;
	WittyPFN_vkAllocateMemory pfn_alloc_memory;
	WittyPFN_vkFreeMemory pfn_free_memory;
	WittyPFN_vkBindBufferMemory pfn_bind_buf_memory;
	WittyPFN_vkBindImageMemory pfn_bind_img_memory;
	WittyPFN_vkMapMemory pfn_map_memory;
	WittyPFN_vkUnmapMemory pfn_unmap_memory;
	WittyPFN_vkCreateImageView pfn_create_image_view;
	WittyPFN_vkDestroyImageView pfn_destroy_image_view;
	WittyPFN_vkCreateShaderModule pfn_create_shader_module;
	WittyPFN_vkDestroyShaderModule pfn_destroy_shader_module;
	WittyPFN_vkCreateRenderPass pfn_create_render_pass;
	WittyPFN_vkDestroyRenderPass pfn_destroy_render_pass;
	WittyPFN_vkCreateFramebuffer pfn_create_framebuffer;
	WittyPFN_vkDestroyFramebuffer pfn_destroy_framebuffer;
	WittyPFN_vkCmdBeginRenderPass pfn_cmd_begin_render_pass;
	WittyPFN_vkCmdEndRenderPass pfn_cmd_end_render_pass;
	WittyPFN_vkCmdPipelineBarrier pfn_cmd_pipeline_barrier;
	WittyPFN_vkCmdCopyImageToBuffer pfn_cmd_copy_image_to_buffer;
	WittyPFN_vkDestroySurfaceKHR pfn_destroy_surface_khr;
	WittyPFN_vkCreateWaylandSurfaceKHR pfn_create_wayland_surface_khr;
	WittyPFN_vkCreateXlibSurfaceKHR pfn_create_xlib_surface_khr;
	WittyPFN_vkCreateSwapchainKHR pfn_create_swapchain_khr;
	WittyPFN_vkDestroySwapchainKHR pfn_destroy_swapchain_khr;
	WittyPFN_vkAcquireNextImageKHR pfn_acquire_next_image_khr;
	WittyPFN_vkQueuePresentKHR pfn_queue_present_khr;

	char error[256];
} WittyVkContext;

static inline void witty_vk_set_error(WittyVkContext *ctx, const char *msg) {
	if (!ctx || !msg) {
		return;
	}
	size_t n = strlen(msg);
	if (n >= sizeof(ctx->error)) {
		n = sizeof(ctx->error) - 1;
	}
	memcpy(ctx->error, msg, n);
	ctx->error[n] = '\0';
}

static inline uint32_t witty_vk_find_memory_type(
	const WittyVkPhysicalDeviceMemoryProperties *props,
	uint32_t type_filter,
	WittyVkFlags required_flags
) {
	for (uint32_t i = 0; i < props->memoryTypeCount && i < WITTY_VK_MAX_MEMORY_TYPES; i++) {
		if ((type_filter & (1U << i)) != 0
			&& (props->memoryTypes[i].propertyFlags & required_flags) == required_flags) {
			return i;
		}
	}
	return UINT32_MAX;
}

static inline uint32_t witty_vk_score_device_type(uint32_t device_type) {
	switch (device_type) {
	case WITTY_VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
		return 4;
	case WITTY_VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
		return 3;
	case WITTY_VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:
		return 2;
	case WITTY_VK_PHYSICAL_DEVICE_TYPE_CPU:
		return 1;
	default:
		return 0;
	}
}

static inline void witty_vk_destroy_offscreen(WittyVkContext *ctx) {
	if (!ctx || !ctx->device) {
		return;
	}
	if (ctx->offscreen_framebuffer) {
		ctx->pfn_destroy_framebuffer(ctx->device, ctx->offscreen_framebuffer, NULL);
		ctx->offscreen_framebuffer = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->offscreen_render_pass) {
		ctx->pfn_destroy_render_pass(ctx->device, ctx->offscreen_render_pass, NULL);
		ctx->offscreen_render_pass = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->offscreen_view) {
		ctx->pfn_destroy_image_view(ctx->device, ctx->offscreen_view, NULL);
		ctx->offscreen_view = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->offscreen_image) {
		ctx->pfn_destroy_image(ctx->device, ctx->offscreen_image, NULL);
		ctx->offscreen_image = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->offscreen_memory) {
		ctx->pfn_free_memory(ctx->device, ctx->offscreen_memory, NULL);
		ctx->offscreen_memory = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->staging_buffer) {
		ctx->pfn_destroy_buffer(ctx->device, ctx->staging_buffer, NULL);
		ctx->staging_buffer = WITTY_VK_NULL_HANDLE;
	}
	if (ctx->staging_memory) {
		ctx->pfn_free_memory(ctx->device, ctx->staging_memory, NULL);
		ctx->staging_memory = WITTY_VK_NULL_HANDLE;
	}
	ctx->offscreen_width = 0;
	ctx->offscreen_height = 0;
}

static inline uint64_t witty_vk_reclaim_idle_memory(WittyVkContext *ctx) {
	if (!ctx || !ctx->device) {
		return 0;
	}
	if (ctx->pfn_device_wait_idle) {
		(void)ctx->pfn_device_wait_idle(ctx->device);
	}
	uint64_t reclaimed = ctx->allocated_bytes;
	witty_vk_destroy_offscreen(ctx);
	ctx->allocated_bytes = 0;
	ctx->reclaimed_bytes += reclaimed;
	return reclaimed;
}

static inline void witty_vk_context_deinit(WittyVkContext *ctx) {
	if (!ctx) {
		return;
	}
	if (ctx->device) {
		if (ctx->pfn_device_wait_idle) {
			(void)ctx->pfn_device_wait_idle(ctx->device);
		}
		witty_vk_destroy_offscreen(ctx);
		if (ctx->swapchain && ctx->pfn_destroy_swapchain_khr) {
			ctx->pfn_destroy_swapchain_khr(ctx->device, ctx->swapchain, NULL);
			ctx->swapchain = WITTY_VK_NULL_HANDLE;
		}
		if (ctx->submit_fence && ctx->pfn_destroy_fence) {
			ctx->pfn_destroy_fence(ctx->device, ctx->submit_fence, NULL);
			ctx->submit_fence = WITTY_VK_NULL_HANDLE;
		}
		if (ctx->command_pool && ctx->pfn_destroy_command_pool) {
			ctx->pfn_destroy_command_pool(ctx->device, ctx->command_pool, NULL);
			ctx->command_pool = WITTY_VK_NULL_HANDLE;
		}
		if (ctx->pfn_destroy_device) {
			ctx->pfn_destroy_device(ctx->device, NULL);
		}
		ctx->device = NULL;
	}
	if (ctx->instance) {
		if (ctx->surface && ctx->pfn_destroy_surface_khr) {
			ctx->pfn_destroy_surface_khr(ctx->instance, ctx->surface, NULL);
			ctx->surface = WITTY_VK_NULL_HANDLE;
		}
		if (ctx->pfn_destroy_instance) {
			ctx->pfn_destroy_instance(ctx->instance, NULL);
		}
		ctx->instance = NULL;
	}
#if WITTY_VULKAN_POSIX
	if (ctx->lib_handle) {
		(void)dlclose(ctx->lib_handle);
		ctx->lib_handle = NULL;
	}
#endif
	ctx->loaded = false;
	ctx->initialized = false;
}

static inline bool witty_vk_loader_open(WittyVkContext *ctx, const char *lib_path) {
	if (!ctx) {
		return false;
	}
	memset(ctx, 0, sizeof(*ctx));
#if !WITTY_VULKAN_POSIX
	(void)lib_path;
	witty_vk_set_error(ctx, "vulkan dynamic loader is only enabled on Linux/BSD");
	return false;
#else
	const char *path = (lib_path && lib_path[0] != '\0') ? lib_path : "libvulkan.so.1";
	ctx->lib_handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
	if (!ctx->lib_handle) {
		const char *dl_err = dlerror();
		witty_vk_set_error(ctx, dl_err ? dl_err : "failed to load libvulkan.so.1");
		return false;
	}
	void *sym = dlsym(ctx->lib_handle, "vkGetInstanceProcAddr");
	if (!sym) {
		witty_vk_set_error(ctx, "vkGetInstanceProcAddr symbol not found");
		witty_vk_context_deinit(ctx);
		return false;
	}
	ctx->pfn_get_instance_proc_addr = (WittyPFN_vkGetInstanceProcAddr)sym;
	ctx->pfn_create_instance = (WittyPFN_vkCreateInstance)ctx->pfn_get_instance_proc_addr(NULL, "vkCreateInstance");
	if (!ctx->pfn_create_instance) {
		witty_vk_set_error(ctx, "vkCreateInstance not available");
		witty_vk_context_deinit(ctx);
		return false;
	}
	ctx->loaded = true;
	return true;
#endif
}

static inline bool witty_vk_load_instance_fns(WittyVkContext *ctx) {
	WittyPFN_vkGetInstanceProcAddr g = ctx->pfn_get_instance_proc_addr;
	WittyVkInstance inst = ctx->instance;
	ctx->pfn_destroy_instance = (WittyPFN_vkDestroyInstance)g(inst, "vkDestroyInstance");
	ctx->pfn_enum_phys_devices = (WittyPFN_vkEnumeratePhysicalDevices)g(inst, "vkEnumeratePhysicalDevices");
	ctx->pfn_get_phys_props = (WittyPFN_vkGetPhysicalDeviceProperties)g(inst, "vkGetPhysicalDeviceProperties");
	ctx->pfn_get_queue_family_props = (WittyPFN_vkGetPhysicalDeviceQueueFamilyProperties)g(inst, "vkGetPhysicalDeviceQueueFamilyProperties");
	ctx->pfn_get_mem_props = (WittyPFN_vkGetPhysicalDeviceMemoryProperties)g(inst, "vkGetPhysicalDeviceMemoryProperties");
	ctx->pfn_create_device = (WittyPFN_vkCreateDevice)g(inst, "vkCreateDevice");
	ctx->pfn_get_device_proc_addr = (WittyPFN_vkGetDeviceProcAddr)g(inst, "vkGetDeviceProcAddr");
	ctx->pfn_destroy_surface_khr = (WittyPFN_vkDestroySurfaceKHR)g(inst, "vkDestroySurfaceKHR");
	ctx->pfn_create_wayland_surface_khr = (WittyPFN_vkCreateWaylandSurfaceKHR)g(inst, "vkCreateWaylandSurfaceKHR");
	ctx->pfn_create_xlib_surface_khr = (WittyPFN_vkCreateXlibSurfaceKHR)g(inst, "vkCreateXlibSurfaceKHR");
	return ctx->pfn_destroy_instance && ctx->pfn_enum_phys_devices && ctx->pfn_get_phys_props
		&& ctx->pfn_get_queue_family_props && ctx->pfn_get_mem_props
		&& ctx->pfn_create_device && ctx->pfn_get_device_proc_addr;
}

static inline bool witty_vk_load_device_fns(WittyVkContext *ctx) {
	WittyPFN_vkGetDeviceProcAddr gd = ctx->pfn_get_device_proc_addr;
	WittyVkDevice dev = ctx->device;
	ctx->pfn_destroy_device = (WittyPFN_vkDestroyDevice)gd(dev, "vkDestroyDevice");
	ctx->pfn_get_device_queue = (WittyPFN_vkGetDeviceQueue)gd(dev, "vkGetDeviceQueue");
	ctx->pfn_device_wait_idle = (WittyPFN_vkDeviceWaitIdle)gd(dev, "vkDeviceWaitIdle");
	ctx->pfn_create_command_pool = (WittyPFN_vkCreateCommandPool)gd(dev, "vkCreateCommandPool");
	ctx->pfn_destroy_command_pool = (WittyPFN_vkDestroyCommandPool)gd(dev, "vkDestroyCommandPool");
	ctx->pfn_alloc_cmd_buffers = (WittyPFN_vkAllocateCommandBuffers)gd(dev, "vkAllocateCommandBuffers");
	ctx->pfn_begin_cmd_buffer = (WittyPFN_vkBeginCommandBuffer)gd(dev, "vkBeginCommandBuffer");
	ctx->pfn_end_cmd_buffer = (WittyPFN_vkEndCommandBuffer)gd(dev, "vkEndCommandBuffer");
	ctx->pfn_reset_cmd_buffer = (WittyPFN_vkResetCommandBuffer)gd(dev, "vkResetCommandBuffer");
	ctx->pfn_queue_submit = (WittyPFN_vkQueueSubmit)gd(dev, "vkQueueSubmit");
	ctx->pfn_create_fence = (WittyPFN_vkCreateFence)gd(dev, "vkCreateFence");
	ctx->pfn_destroy_fence = (WittyPFN_vkDestroyFence)gd(dev, "vkDestroyFence");
	ctx->pfn_wait_for_fences = (WittyPFN_vkWaitForFences)gd(dev, "vkWaitForFences");
	ctx->pfn_reset_fences = (WittyPFN_vkResetFences)gd(dev, "vkResetFences");
	ctx->pfn_create_buffer = (WittyPFN_vkCreateBuffer)gd(dev, "vkCreateBuffer");
	ctx->pfn_destroy_buffer = (WittyPFN_vkDestroyBuffer)gd(dev, "vkDestroyBuffer");
	ctx->pfn_get_buf_mem_reqs = (WittyPFN_vkGetBufferMemoryRequirements)gd(dev, "vkGetBufferMemoryRequirements");
	ctx->pfn_create_image = (WittyPFN_vkCreateImage)gd(dev, "vkCreateImage");
	ctx->pfn_destroy_image = (WittyPFN_vkDestroyImage)gd(dev, "vkDestroyImage");
	ctx->pfn_get_img_mem_reqs = (WittyPFN_vkGetImageMemoryRequirements)gd(dev, "vkGetImageMemoryRequirements");
	ctx->pfn_alloc_memory = (WittyPFN_vkAllocateMemory)gd(dev, "vkAllocateMemory");
	ctx->pfn_free_memory = (WittyPFN_vkFreeMemory)gd(dev, "vkFreeMemory");
	ctx->pfn_bind_buf_memory = (WittyPFN_vkBindBufferMemory)gd(dev, "vkBindBufferMemory");
	ctx->pfn_bind_img_memory = (WittyPFN_vkBindImageMemory)gd(dev, "vkBindImageMemory");
	ctx->pfn_map_memory = (WittyPFN_vkMapMemory)gd(dev, "vkMapMemory");
	ctx->pfn_unmap_memory = (WittyPFN_vkUnmapMemory)gd(dev, "vkUnmapMemory");
	ctx->pfn_create_image_view = (WittyPFN_vkCreateImageView)gd(dev, "vkCreateImageView");
	ctx->pfn_destroy_image_view = (WittyPFN_vkDestroyImageView)gd(dev, "vkDestroyImageView");
	ctx->pfn_create_shader_module = (WittyPFN_vkCreateShaderModule)gd(dev, "vkCreateShaderModule");
	ctx->pfn_destroy_shader_module = (WittyPFN_vkDestroyShaderModule)gd(dev, "vkDestroyShaderModule");
	ctx->pfn_create_render_pass = (WittyPFN_vkCreateRenderPass)gd(dev, "vkCreateRenderPass");
	ctx->pfn_destroy_render_pass = (WittyPFN_vkDestroyRenderPass)gd(dev, "vkDestroyRenderPass");
	ctx->pfn_create_framebuffer = (WittyPFN_vkCreateFramebuffer)gd(dev, "vkCreateFramebuffer");
	ctx->pfn_destroy_framebuffer = (WittyPFN_vkDestroyFramebuffer)gd(dev, "vkDestroyFramebuffer");
	ctx->pfn_cmd_begin_render_pass = (WittyPFN_vkCmdBeginRenderPass)gd(dev, "vkCmdBeginRenderPass");
	ctx->pfn_cmd_end_render_pass = (WittyPFN_vkCmdEndRenderPass)gd(dev, "vkCmdEndRenderPass");
	ctx->pfn_cmd_pipeline_barrier = (WittyPFN_vkCmdPipelineBarrier)gd(dev, "vkCmdPipelineBarrier");
	ctx->pfn_cmd_copy_image_to_buffer = (WittyPFN_vkCmdCopyImageToBuffer)gd(dev, "vkCmdCopyImageToBuffer");
	ctx->pfn_create_swapchain_khr = (WittyPFN_vkCreateSwapchainKHR)gd(dev, "vkCreateSwapchainKHR");
	ctx->pfn_destroy_swapchain_khr = (WittyPFN_vkDestroySwapchainKHR)gd(dev, "vkDestroySwapchainKHR");
	ctx->pfn_acquire_next_image_khr = (WittyPFN_vkAcquireNextImageKHR)gd(dev, "vkAcquireNextImageKHR");
	ctx->pfn_queue_present_khr = (WittyPFN_vkQueuePresentKHR)gd(dev, "vkQueuePresentKHR");
	return ctx->pfn_destroy_device && ctx->pfn_get_device_queue && ctx->pfn_create_command_pool
		&& ctx->pfn_alloc_cmd_buffers && ctx->pfn_begin_cmd_buffer && ctx->pfn_end_cmd_buffer
		&& ctx->pfn_queue_submit && ctx->pfn_create_fence && ctx->pfn_wait_for_fences
		&& ctx->pfn_create_buffer && ctx->pfn_create_image && ctx->pfn_alloc_memory
		&& ctx->pfn_bind_buf_memory && ctx->pfn_bind_img_memory && ctx->pfn_map_memory
		&& ctx->pfn_create_image_view && ctx->pfn_create_shader_module
		&& ctx->pfn_create_render_pass && ctx->pfn_create_framebuffer
		&& ctx->pfn_cmd_begin_render_pass && ctx->pfn_cmd_end_render_pass
		&& ctx->pfn_cmd_pipeline_barrier && ctx->pfn_cmd_copy_image_to_buffer;
}

static inline bool witty_vk_context_init_headless(WittyVkContext *ctx, const char *lib_path) {
	if (!witty_vk_loader_open(ctx, lib_path)) {
		return false;
	}
	WittyVkApplicationInfo app_info;
	memset(&app_info, 0, sizeof(app_info));
	app_info.sType = WITTY_VK_STRUCTURE_TYPE_APPLICATION_INFO;
	app_info.pApplicationName = "witty";
	app_info.applicationVersion = WITTY_VK_MAKE_API_VERSION(0, 0, 15, 0);
	app_info.pEngineName = "witty-vulkan";
	app_info.engineVersion = WITTY_VK_MAKE_API_VERSION(0, 0, 15, 0);
	app_info.apiVersion = WITTY_VK_API_VERSION_1_0;

	WittyVkInstanceCreateInfo inst_info;
	memset(&inst_info, 0, sizeof(inst_info));
	inst_info.sType = WITTY_VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
	inst_info.pApplicationInfo = &app_info;

	WittyVkResult res = ctx->pfn_create_instance(&inst_info, NULL, &ctx->instance);
	if (res != WITTY_VK_SUCCESS || !ctx->instance) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateInstance failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}
	if (!witty_vk_load_instance_fns(ctx)) {
		witty_vk_set_error(ctx, "failed to resolve required Vulkan instance functions");
		witty_vk_context_deinit(ctx);
		return false;
	}

	uint32_t dev_count = 0;
	res = ctx->pfn_enum_phys_devices(ctx->instance, &dev_count, NULL);
	if (res != WITTY_VK_SUCCESS || dev_count == 0) {
		witty_vk_set_error(ctx, "no Vulkan physical devices available");
		witty_vk_context_deinit(ctx);
		return false;
	}
	if (dev_count > 16) {
		dev_count = 16;
	}
	WittyVkPhysicalDevice devices[16];
	memset(devices, 0, sizeof(devices));
	res = ctx->pfn_enum_phys_devices(ctx->instance, &dev_count, devices);
	if (res != WITTY_VK_SUCCESS && res != 5 /* VK_INCOMPLETE */) {
		snprintf(ctx->error, sizeof(ctx->error), "vkEnumeratePhysicalDevices failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}

	bool found = false;
	uint32_t best_score = 0;
	WittyVkPhysicalDeviceProperties best_props;
	memset(&best_props, 0, sizeof(best_props));
	uint32_t best_family = 0;

	for (uint32_t i = 0; i < dev_count; i++) {
		WittyVkPhysicalDeviceProperties props;
		memset(&props, 0, sizeof(props));
		ctx->pfn_get_phys_props(devices[i], &props);

		uint32_t q_count = 0;
		ctx->pfn_get_queue_family_props(devices[i], &q_count, NULL);
		if (q_count == 0) {
			continue;
		}
		if (q_count > 32) {
			q_count = 32;
		}
		WittyVkQueueFamilyProperties qprops[32];
		memset(qprops, 0, sizeof(qprops));
		ctx->pfn_get_queue_family_props(devices[i], &q_count, qprops);
		int32_t gfx_family = -1;
		for (uint32_t q = 0; q < q_count; q++) {
			if ((qprops[q].queueFlags & WITTY_VK_QUEUE_GRAPHICS_BIT) != 0 && qprops[q].queueCount > 0) {
				gfx_family = (int32_t)q;
				break;
			}
		}
		if (gfx_family < 0) {
			continue;
		}
		uint32_t score = witty_vk_score_device_type(props.deviceType);
		if (!found || score > best_score) {
			found = true;
			best_score = score;
			ctx->physical_device = devices[i];
			best_family = (uint32_t)gfx_family;
			best_props = props;
		}
	}
	if (!found) {
		witty_vk_set_error(ctx, "no Vulkan device with graphics queue found");
		witty_vk_context_deinit(ctx);
		return false;
	}

	ctx->graphics_family = best_family;
	ctx->api_version = best_props.apiVersion;
	ctx->vendor_id = best_props.vendorID;
	ctx->device_id = best_props.deviceID;
	ctx->device_type = best_props.deviceType;
	memcpy(ctx->device_name, best_props.deviceName, sizeof(ctx->device_name));
	ctx->device_name[sizeof(ctx->device_name) - 1] = '\0';
	ctx->pfn_get_mem_props(ctx->physical_device, &ctx->mem_props);

	float priority = 1.0f;
	WittyVkDeviceQueueCreateInfo queue_info;
	memset(&queue_info, 0, sizeof(queue_info));
	queue_info.sType = WITTY_VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
	queue_info.queueFamilyIndex = ctx->graphics_family;
	queue_info.queueCount = 1;
	queue_info.pQueuePriorities = &priority;

	WittyVkDeviceCreateInfo dev_info;
	memset(&dev_info, 0, sizeof(dev_info));
	dev_info.sType = WITTY_VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
	dev_info.queueCreateInfoCount = 1;
	dev_info.pQueueCreateInfos = &queue_info;

	res = ctx->pfn_create_device(ctx->physical_device, &dev_info, NULL, &ctx->device);
	if (res != WITTY_VK_SUCCESS || !ctx->device) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateDevice failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}
	if (!witty_vk_load_device_fns(ctx)) {
		witty_vk_set_error(ctx, "failed to resolve required Vulkan device functions");
		witty_vk_context_deinit(ctx);
		return false;
	}
	ctx->pfn_get_device_queue(ctx->device, ctx->graphics_family, 0, &ctx->graphics_queue);

	WittyVkCommandPoolCreateInfo pool_info;
	memset(&pool_info, 0, sizeof(pool_info));
	pool_info.sType = WITTY_VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
	pool_info.flags = WITTY_VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
	pool_info.queueFamilyIndex = ctx->graphics_family;
	res = ctx->pfn_create_command_pool(ctx->device, &pool_info, NULL, &ctx->command_pool);
	if (res != WITTY_VK_SUCCESS) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateCommandPool failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}

	WittyVkCommandBufferAllocateInfo cmd_info;
	memset(&cmd_info, 0, sizeof(cmd_info));
	cmd_info.sType = WITTY_VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
	cmd_info.commandPool = ctx->command_pool;
	cmd_info.level = WITTY_VK_COMMAND_BUFFER_LEVEL_PRIMARY;
	cmd_info.commandBufferCount = 1;
	res = ctx->pfn_alloc_cmd_buffers(ctx->device, &cmd_info, &ctx->command_buffer);
	if (res != WITTY_VK_SUCCESS) {
		snprintf(ctx->error, sizeof(ctx->error), "vkAllocateCommandBuffers failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}

	WittyVkFenceCreateInfo fence_info;
	memset(&fence_info, 0, sizeof(fence_info));
	fence_info.sType = WITTY_VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
	res = ctx->pfn_create_fence(ctx->device, &fence_info, NULL, &ctx->submit_fence);
	if (res != WITTY_VK_SUCCESS) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateFence failed: %d", res);
		witty_vk_context_deinit(ctx);
		return false;
	}

	ctx->initialized = true;
	return true;
}

static inline bool witty_vk_create_shader_module(
	WittyVkContext *ctx,
	const uint8_t *spirv_bytes,
	size_t spirv_len,
	WittyVkShaderModule *out_module
) {
	if (!ctx || !ctx->initialized || !spirv_bytes || !out_module) {
		return false;
	}
	if (spirv_len < 20 || (spirv_len % 4) != 0) {
		witty_vk_set_error(ctx, "invalid SPIR-V module length");
		return false;
	}
	uint32_t magic = 0;
	memcpy(&magic, spirv_bytes, sizeof(magic));
	if (magic != WITTY_VK_SPIRV_MAGIC) {
		witty_vk_set_error(ctx, "invalid SPIR-V magic header");
		return false;
	}
	WittyVkShaderModuleCreateInfo info;
	memset(&info, 0, sizeof(info));
	info.sType = WITTY_VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
	info.codeSize = spirv_len;
	info.pCode = (const uint32_t *)spirv_bytes;
	WittyVkResult res = ctx->pfn_create_shader_module(ctx->device, &info, NULL, out_module);
	if (res != WITTY_VK_SUCCESS) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateShaderModule failed: %d", res);
		return false;
	}
	return true;
}

static inline bool witty_vk_ensure_offscreen(WittyVkContext *ctx, uint32_t width, uint32_t height) {
	if (width == 0 || height == 0 || width > 8192 || height > 8192) {
		witty_vk_set_error(ctx, "invalid offscreen dimensions");
		return false;
	}
	if (ctx->offscreen_image && ctx->offscreen_width == width && ctx->offscreen_height == height) {
		return true;
	}
	(void)witty_vk_reclaim_idle_memory(ctx);

	WittyVkImageCreateInfo img_info;
	memset(&img_info, 0, sizeof(img_info));
	img_info.sType = WITTY_VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
	img_info.imageType = WITTY_VK_IMAGE_TYPE_2D;
	img_info.format = WITTY_VK_FORMAT_R8G8B8A8_UNORM;
	img_info.extent.width = width;
	img_info.extent.height = height;
	img_info.extent.depth = 1;
	img_info.mipLevels = 1;
	img_info.arrayLayers = 1;
	img_info.samples = WITTY_VK_SAMPLE_COUNT_1_BIT;
	img_info.tiling = WITTY_VK_IMAGE_TILING_OPTIMAL;
	img_info.usage = WITTY_VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | WITTY_VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
	img_info.sharingMode = WITTY_VK_SHARING_MODE_EXCLUSIVE;
	img_info.initialLayout = WITTY_VK_IMAGE_LAYOUT_UNDEFINED;

	WittyVkResult res = ctx->pfn_create_image(ctx->device, &img_info, NULL, &ctx->offscreen_image);
	if (res != WITTY_VK_SUCCESS) {
		snprintf(ctx->error, sizeof(ctx->error), "vkCreateImage failed: %d", res);
		return false;
	}
	WittyVkMemoryRequirements img_reqs;
	ctx->pfn_get_img_mem_reqs(ctx->device, ctx->offscreen_image, &img_reqs);
	uint32_t img_mem_type = witty_vk_find_memory_type(&ctx->mem_props, img_reqs.memoryTypeBits, WITTY_VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
	if (img_mem_type == UINT32_MAX) {
		img_mem_type = witty_vk_find_memory_type(&ctx->mem_props, img_reqs.memoryTypeBits, 0);
	}
	if (img_mem_type == UINT32_MAX) {
		witty_vk_set_error(ctx, "no suitable memory type for offscreen image");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	WittyVkMemoryAllocateInfo img_alloc;
	memset(&img_alloc, 0, sizeof(img_alloc));
	img_alloc.sType = WITTY_VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
	img_alloc.allocationSize = img_reqs.size;
	img_alloc.memoryTypeIndex = img_mem_type;
	res = ctx->pfn_alloc_memory(ctx->device, &img_alloc, NULL, &ctx->offscreen_memory);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkAllocateMemory (image) failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	ctx->allocated_bytes += (uint64_t)img_reqs.size;
	res = ctx->pfn_bind_img_memory(ctx->device, ctx->offscreen_image, ctx->offscreen_memory, 0);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkBindImageMemory failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}

	WittyVkImageViewCreateInfo view_info;
	memset(&view_info, 0, sizeof(view_info));
	view_info.sType = WITTY_VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
	view_info.image = ctx->offscreen_image;
	view_info.viewType = WITTY_VK_IMAGE_VIEW_TYPE_2D;
	view_info.format = WITTY_VK_FORMAT_R8G8B8A8_UNORM;
	view_info.subresourceRange.aspectMask = WITTY_VK_IMAGE_ASPECT_COLOR_BIT;
	view_info.subresourceRange.levelCount = 1;
	view_info.subresourceRange.layerCount = 1;
	res = ctx->pfn_create_image_view(ctx->device, &view_info, NULL, &ctx->offscreen_view);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkCreateImageView failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}

	WittyVkAttachmentDescription color_att;
	memset(&color_att, 0, sizeof(color_att));
	color_att.format = WITTY_VK_FORMAT_R8G8B8A8_UNORM;
	color_att.samples = WITTY_VK_SAMPLE_COUNT_1_BIT;
	color_att.loadOp = WITTY_VK_ATTACHMENT_LOAD_OP_CLEAR;
	color_att.storeOp = WITTY_VK_ATTACHMENT_STORE_OP_STORE;
	color_att.stencilLoadOp = WITTY_VK_ATTACHMENT_LOAD_OP_DONT_CARE;
	color_att.stencilStoreOp = WITTY_VK_ATTACHMENT_STORE_OP_DONT_CARE;
	color_att.initialLayout = WITTY_VK_IMAGE_LAYOUT_UNDEFINED;
	color_att.finalLayout = WITTY_VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;

	WittyVkAttachmentReference color_ref;
	color_ref.attachment = 0;
	color_ref.layout = WITTY_VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;

	WittyVkSubpassDescription subpass;
	memset(&subpass, 0, sizeof(subpass));
	subpass.pipelineBindPoint = WITTY_VK_PIPELINE_BIND_POINT_GRAPHICS;
	subpass.colorAttachmentCount = 1;
	subpass.pColorAttachments = &color_ref;

	WittyVkRenderPassCreateInfo rp_info;
	memset(&rp_info, 0, sizeof(rp_info));
	rp_info.sType = WITTY_VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
	rp_info.attachmentCount = 1;
	rp_info.pAttachments = &color_att;
	rp_info.subpassCount = 1;
	rp_info.pSubpasses = &subpass;
	res = ctx->pfn_create_render_pass(ctx->device, &rp_info, NULL, &ctx->offscreen_render_pass);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkCreateRenderPass failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}

	WittyVkFramebufferCreateInfo fb_info;
	memset(&fb_info, 0, sizeof(fb_info));
	fb_info.sType = WITTY_VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
	fb_info.renderPass = ctx->offscreen_render_pass;
	fb_info.attachmentCount = 1;
	fb_info.pAttachments = &ctx->offscreen_view;
	fb_info.width = width;
	fb_info.height = height;
	fb_info.layers = 1;
	res = ctx->pfn_create_framebuffer(ctx->device, &fb_info, NULL, &ctx->offscreen_framebuffer);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkCreateFramebuffer failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}

	WittyVkDeviceSize buf_size = (WittyVkDeviceSize)width * (WittyVkDeviceSize)height * 4ULL;
	WittyVkBufferCreateInfo buf_info;
	memset(&buf_info, 0, sizeof(buf_info));
	buf_info.sType = WITTY_VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
	buf_info.size = buf_size;
	buf_info.usage = WITTY_VK_BUFFER_USAGE_TRANSFER_DST_BIT;
	buf_info.sharingMode = WITTY_VK_SHARING_MODE_EXCLUSIVE;
	res = ctx->pfn_create_buffer(ctx->device, &buf_info, NULL, &ctx->staging_buffer);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkCreateBuffer failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	WittyVkMemoryRequirements buf_reqs;
	ctx->pfn_get_buf_mem_reqs(ctx->device, ctx->staging_buffer, &buf_reqs);
	uint32_t buf_mem_type = witty_vk_find_memory_type(
		&ctx->mem_props,
		buf_reqs.memoryTypeBits,
		WITTY_VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | WITTY_VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
	);
	if (buf_mem_type == UINT32_MAX) {
		witty_vk_set_error(ctx, "no host-visible coherent memory type for staging buffer");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	WittyVkMemoryAllocateInfo buf_alloc;
	memset(&buf_alloc, 0, sizeof(buf_alloc));
	buf_alloc.sType = WITTY_VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
	buf_alloc.allocationSize = buf_reqs.size;
	buf_alloc.memoryTypeIndex = buf_mem_type;
	res = ctx->pfn_alloc_memory(ctx->device, &buf_alloc, NULL, &ctx->staging_memory);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkAllocateMemory (staging) failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	ctx->allocated_bytes += (uint64_t)buf_reqs.size;
	res = ctx->pfn_bind_buf_memory(ctx->device, ctx->staging_buffer, ctx->staging_memory, 0);
	if (res != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkBindBufferMemory failed");
		witty_vk_destroy_offscreen(ctx);
		return false;
	}
	ctx->offscreen_width = width;
	ctx->offscreen_height = height;
	return true;
}

static inline bool witty_vk_offscreen_render_clear(
	WittyVkContext *ctx,
	uint32_t width,
	uint32_t height,
	float r,
	float g,
	float b,
	float a,
	uint8_t *out_rgba,
	size_t out_bytes
) {
	if (!ctx || !ctx->initialized || !out_rgba) {
		return false;
	}
	size_t needed = (size_t)width * (size_t)height * 4U;
	if (out_bytes < needed) {
		witty_vk_set_error(ctx, "output buffer too small");
		return false;
	}
	if (!witty_vk_ensure_offscreen(ctx, width, height)) {
		return false;
	}
	(void)ctx->pfn_reset_fences(ctx->device, 1, &ctx->submit_fence);
	(void)ctx->pfn_reset_cmd_buffer(ctx->command_buffer, 0);

	WittyVkCommandBufferBeginInfo begin_info;
	memset(&begin_info, 0, sizeof(begin_info));
	begin_info.sType = WITTY_VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
	begin_info.flags = WITTY_VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
	if (ctx->pfn_begin_cmd_buffer(ctx->command_buffer, &begin_info) != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkBeginCommandBuffer failed");
		return false;
	}

	WittyVkClearColorValue clear_val;
	clear_val.float32[0] = r;
	clear_val.float32[1] = g;
	clear_val.float32[2] = b;
	clear_val.float32[3] = a;

	WittyVkRenderPassBeginInfo rp_begin;
	memset(&rp_begin, 0, sizeof(rp_begin));
	rp_begin.sType = WITTY_VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
	rp_begin.renderPass = ctx->offscreen_render_pass;
	rp_begin.framebuffer = ctx->offscreen_framebuffer;
	rp_begin.renderArea.extent.width = width;
	rp_begin.renderArea.extent.height = height;
	rp_begin.clearValueCount = 1;
	rp_begin.pClearValues = &clear_val;

	ctx->pfn_cmd_begin_render_pass(ctx->command_buffer, &rp_begin, WITTY_VK_SUBPASS_CONTENTS_INLINE);
	ctx->pfn_cmd_end_render_pass(ctx->command_buffer);

	WittyVkBufferImageCopy region;
	memset(&region, 0, sizeof(region));
	region.imageSubresource.aspectMask = WITTY_VK_IMAGE_ASPECT_COLOR_BIT;
	region.imageSubresource.layerCount = 1;
	region.imageExtent.width = width;
	region.imageExtent.height = height;
	region.imageExtent.depth = 1;
	ctx->pfn_cmd_copy_image_to_buffer(
		ctx->command_buffer,
		ctx->offscreen_image,
		WITTY_VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
		ctx->staging_buffer,
		1,
		&region
	);

	if (ctx->pfn_end_cmd_buffer(ctx->command_buffer) != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkEndCommandBuffer failed");
		return false;
	}

	WittyVkSubmitInfo submit_info;
	memset(&submit_info, 0, sizeof(submit_info));
	submit_info.sType = WITTY_VK_STRUCTURE_TYPE_SUBMIT_INFO;
	submit_info.commandBufferCount = 1;
	submit_info.pCommandBuffers = &ctx->command_buffer;
	if (ctx->pfn_queue_submit(ctx->graphics_queue, 1, &submit_info, ctx->submit_fence) != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkQueueSubmit failed");
		return false;
	}
	if (ctx->pfn_wait_for_fences(ctx->device, 1, &ctx->submit_fence, 1, UINT64_MAX) != WITTY_VK_SUCCESS) {
		witty_vk_set_error(ctx, "vkWaitForFences failed");
		return false;
	}

	void *mapped = NULL;
	if (ctx->pfn_map_memory(ctx->device, ctx->staging_memory, 0, (WittyVkDeviceSize)needed, 0, &mapped) != WITTY_VK_SUCCESS || !mapped) {
		witty_vk_set_error(ctx, "vkMapMemory failed");
		return false;
	}
	memcpy(out_rgba, mapped, needed);
	ctx->pfn_unmap_memory(ctx->device, ctx->staging_memory);
	return true;
}

#endif /* WITTY_VULKAN_DLOPEN_H */

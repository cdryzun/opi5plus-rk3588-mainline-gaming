/*
 * vk_submit_latency - Vulkan queue submit round-trip latency micro-benchmark.
 *
 * Measures the wall time of  vkQueueSubmit() + vkWaitForFences()  for
 *   - "empty":   an empty command buffer
 *   - "compute": a command buffer with one light compute dispatch
 * on the first compute-capable queue.  Zero dependencies besides libvulkan.so.1
 * (loaded with dlopen; Vulkan headers are only needed at build time).
 * The compute SPIR-V is embedded (latency_spv.h, built from latency.comp).
 *
 * Build:  cc -O2 -o vk_submit_latency vk_submit_latency.c -ldl
 * Output: one JSON document on stdout; diagnostics on stderr.
 * Exit:   0 ok, 1 runtime/Vulkan failure (JSON with "error" still printed), 2 usage.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <vulkan/vulkan.h>

#include "latency_spv.h"

#define BENCH_VERSION "1.0"
#define WAIT_TIMEOUT_NS (10ULL * 1000 * 1000 * 1000)

struct opts {
    int warmup;
    int iterations;
    int groups;      /* workgroups of 64 invocations */
    int device;      /* -1 = auto */
    int icd_name;    /* print device info only */
    int list;
    int do_empty, do_compute;
};

static void json_str(const char *s)
{
    putchar('"');
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') printf("\\%c", c);
        else if (c < 0x20) printf("\\u%04x", c);
        else putchar(c);
    }
    putchar('"');
}

static int fail(const char *stage, const char *detail, int vkres)
{
    fprintf(stderr, "vk_submit_latency: %s failed: %s (VkResult=%d)\n", stage, detail, vkres);
    printf("{\"tool\":\"vk_submit_latency\",\"version\":\"" BENCH_VERSION "\",\"ok\":false,\"error\":{\"stage\":");
    json_str(stage);
    printf(",\"detail\":");
    json_str(detail);
    printf(",\"vk_result\":%d}}\n", vkres);
    fflush(stdout);
    fflush(stderr);
    return 1;
}

static void usage(FILE *f)
{
    fprintf(f,
        "usage: vk_submit_latency [options]\n"
        "  --icd-name        print deviceName/driverVersion of the selected device (JSON) and exit\n"
        "  --list            list all physical devices (JSON) and exit\n"
        "  --device N        physical device index (default: first non-CPU device, else 0)\n"
        "  --warmup N        warm-up submissions per mode (default 200)\n"
        "  --iterations M    timed submissions per mode (default 2000)\n"
        "  --groups G        compute workgroups (64 invocations each, default 256)\n"
        "  --mode MODE       empty | compute | both (default both)\n"
        "  -h, --help        this text\n"
        "Honours VK_ICD_FILENAMES / VK_DRIVER_FILES.  Times in microseconds.\n");
}

static uint64_t now_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static int cmp_u64(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static double pct_us(const uint64_t *sorted, int n, double p)
{
    int idx = (int)((p / 100.0) * n + 0.999999) - 1; /* nearest rank */
    if (idx < 0) idx = 0;
    if (idx >= n) idx = n - 1;
    return sorted[idx] / 1000.0;
}

static void fmt_stats(char *out, size_t outsz, const char *name, uint64_t *v, int n, uint64_t *submit_v)
{
    double sum = 0, ssum = 0;
    for (int i = 0; i < n; i++) { sum += v[i]; ssum += submit_v[i]; }
    qsort(v, n, sizeof(*v), cmp_u64);
    snprintf(out, outsz, "\"%s\":{\"samples\":%d,\"avg_us\":%.3f,\"p50_us\":%.3f,\"p95_us\":%.3f,\"p99_us\":%.3f,"
           "\"min_us\":%.3f,\"max_us\":%.3f,\"submit_call_avg_us\":%.3f}",
           name, n, sum / n / 1000.0, pct_us(v, n, 50), pct_us(v, n, 95), pct_us(v, n, 99),
           v[0] / 1000.0, v[n - 1] / 1000.0, ssum / n / 1000.0);
}

#define VK_FN(name) static PFN_##name p_##name
VK_FN(vkGetInstanceProcAddr);
VK_FN(vkCreateInstance);
VK_FN(vkDestroyInstance);
VK_FN(vkEnumeratePhysicalDevices);
VK_FN(vkGetPhysicalDeviceProperties);
VK_FN(vkGetPhysicalDeviceQueueFamilyProperties);
VK_FN(vkGetPhysicalDeviceMemoryProperties);
VK_FN(vkCreateDevice);
VK_FN(vkDestroyDevice);
VK_FN(vkGetDeviceProcAddr);
#define DEV_FN(name) static PFN_##name p_##name
DEV_FN(vkGetDeviceQueue);
DEV_FN(vkCreateCommandPool);
DEV_FN(vkDestroyCommandPool);
DEV_FN(vkAllocateCommandBuffers);
DEV_FN(vkBeginCommandBuffer);
DEV_FN(vkEndCommandBuffer);
DEV_FN(vkCreateFence);
DEV_FN(vkDestroyFence);
DEV_FN(vkResetFences);
DEV_FN(vkWaitForFences);
DEV_FN(vkQueueSubmit);
DEV_FN(vkCreateShaderModule);
DEV_FN(vkDestroyShaderModule);
DEV_FN(vkCreateDescriptorSetLayout);
DEV_FN(vkDestroyDescriptorSetLayout);
DEV_FN(vkCreatePipelineLayout);
DEV_FN(vkDestroyPipelineLayout);
DEV_FN(vkCreateComputePipelines);
DEV_FN(vkDestroyPipeline);
DEV_FN(vkCreateDescriptorPool);
DEV_FN(vkDestroyDescriptorPool);
DEV_FN(vkAllocateDescriptorSets);
DEV_FN(vkUpdateDescriptorSets);
DEV_FN(vkCreateBuffer);
DEV_FN(vkDestroyBuffer);
DEV_FN(vkGetBufferMemoryRequirements);
DEV_FN(vkAllocateMemory);
DEV_FN(vkFreeMemory);
DEV_FN(vkMapMemory);
DEV_FN(vkUnmapMemory);
DEV_FN(vkBindBufferMemory);
DEV_FN(vkCmdBindPipeline);
DEV_FN(vkCmdBindDescriptorSets);
DEV_FN(vkCmdDispatch);
DEV_FN(vkCmdPipelineBarrier);
DEV_FN(vkDeviceWaitIdle);

static const char *dev_type_str(VkPhysicalDeviceType t)
{
    switch (t) {
    case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: return "integrated";
    case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU: return "discrete";
    case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU: return "virtual";
    case VK_PHYSICAL_DEVICE_TYPE_CPU: return "cpu";
    default: return "other";
    }
}

static void print_device_json(const VkPhysicalDeviceProperties *p)
{
    uint32_t dv = p->driverVersion;
    printf("{\"deviceName\":");
    json_str(p->deviceName);
    printf(",\"deviceType\":\"%s\",\"vendorID\":\"0x%04x\",\"deviceID\":\"0x%04x\","
           "\"driverVersion\":%u,\"driverVersionStr\":\"%u.%u.%u\",\"apiVersion\":\"%u.%u.%u\"}",
           dev_type_str(p->deviceType), p->vendorID, p->deviceID, dv,
           VK_API_VERSION_MAJOR(dv), VK_API_VERSION_MINOR(dv), VK_API_VERSION_PATCH(dv),
           VK_API_VERSION_MAJOR(p->apiVersion), VK_API_VERSION_MINOR(p->apiVersion),
           VK_API_VERSION_PATCH(p->apiVersion));
}

static uint32_t find_host_memtype(const VkPhysicalDeviceMemoryProperties *mp, uint32_t bits)
{
    VkMemoryPropertyFlags want = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    for (uint32_t i = 0; i < mp->memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mp->memoryTypes[i].propertyFlags & want) == want)
            return i;
    return UINT32_MAX;
}

#define CHECK(stage, expr) do { VkResult r_ = (expr); if (r_ != VK_SUCCESS) { rc = fail(stage, #expr, r_); goto out; } } while (0)

static int run_mode(VkDevice dev, VkQueue queue, VkCommandBuffer cb, VkFence fence,
                    const char *name, int warmup, int iters, char *res, size_t ressz,
                    int *in_flight_aborted)
{
    VkSubmitInfo si = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cb };
    uint64_t *tot = malloc(sizeof(*tot) * iters), *sub = malloc(sizeof(*sub) * iters);
    int rc = 0;
    if (!tot || !sub) { free(tot); free(sub); return fail("alloc", "out of memory", 0); }
    for (int i = 0; i < warmup + iters; i++) {
        VkResult r = p_vkResetFences(dev, 1, &fence);
        if (r != VK_SUCCESS) { rc = fail(name, "vkResetFences", r); goto out; }
        uint64_t t0 = now_ns();
        r = p_vkQueueSubmit(queue, 1, &si, fence);
        uint64_t t1 = now_ns();
        if (r != VK_SUCCESS) { rc = fail(name, "vkQueueSubmit", r); goto out; }
        r = p_vkWaitForFences(dev, 1, &fence, VK_TRUE, WAIT_TIMEOUT_NS);
        uint64_t t2 = now_ns();
        if (r != VK_SUCCESS) {
            if (in_flight_aborted) *in_flight_aborted = 1;
            rc = fail(name, "vkWaitForFences", r);
            goto out;
        }
        if (i >= warmup) { tot[i - warmup] = t2 - t0; sub[i - warmup] = t1 - t0; }
    }
    fmt_stats(res, ressz, name, tot, iters, sub);
out:
    free(tot);
    free(sub);
    return rc;
}

static int parse_int_arg(const char *flag, const char *s, int minv, int *dst)
{
    if (!s || !*s) {
        fprintf(stderr, "bad value for %s\n", flag);
        return -1;
    }
    errno = 0;
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (errno != 0 || *end != '\0' || v < minv || v > INT_MAX) {
        fprintf(stderr, "bad value for %s: %s\n", flag, s);
        return -1;
    }
    *dst = (int)v;
    return 0;
}

int main(int argc, char **argv)
{
    struct opts o = { .warmup = 200, .iterations = 2000, .groups = 256, .device = -1, .do_empty = 1, .do_compute = 1 };
    int rc = 0;
    int in_flight_aborted = 0;

    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
#define NEXT_INT(dst, minv) do { if (i + 1 >= argc) { usage(stderr); return 2; } \
        if (parse_int_arg(a, argv[++i], (minv), &(dst)) != 0) return 2; } while (0)
        if (!strcmp(a, "--icd-name")) o.icd_name = 1;
        else if (!strcmp(a, "--list")) o.list = 1;
        else if (!strcmp(a, "--device")) NEXT_INT(o.device, 0);
        else if (!strcmp(a, "--warmup")) NEXT_INT(o.warmup, 0);
        else if (!strcmp(a, "--iterations")) NEXT_INT(o.iterations, 1);
        else if (!strcmp(a, "--groups")) NEXT_INT(o.groups, 1);
        else if (!strcmp(a, "--mode")) {
            if (i + 1 >= argc) { usage(stderr); return 2; }
            const char *m = argv[++i];
            o.do_empty = !strcmp(m, "empty") || !strcmp(m, "both");
            o.do_compute = !strcmp(m, "compute") || !strcmp(m, "both");
            if (!o.do_empty && !o.do_compute) { usage(stderr); return 2; }
        } else if (!strcmp(a, "-h") || !strcmp(a, "--help")) { usage(stdout); return 0; }
        else { fprintf(stderr, "unknown option: %s\n", a); usage(stderr); return 2; }
    }
    if (o.warmup > INT_MAX - o.iterations || (size_t)o.iterations > SIZE_MAX / sizeof(uint64_t)) {
        fprintf(stderr, "warmup + iterations exceeds supported integer range\n");
        return 2;
    }

    void *lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        const char *e = dlerror();
        return fail("load_libvulkan", e ? e : "dlopen failed", 0);
    }
    p_vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
    if (!p_vkGetInstanceProcAddr) return fail("load_libvulkan", "vkGetInstanceProcAddr missing", 0);
    p_vkCreateInstance = (PFN_vkCreateInstance)p_vkGetInstanceProcAddr(NULL, "vkCreateInstance");

    VkInstance inst = VK_NULL_HANDLE;
    VkDevice dev = VK_NULL_HANDLE;
    VkCommandPool pool = VK_NULL_HANDLE;
    VkFence fence = VK_NULL_HANDLE;
    VkShaderModule sm = VK_NULL_HANDLE;
    VkDescriptorSetLayout dsl = VK_NULL_HANDLE;
    VkPipelineLayout pl = VK_NULL_HANDLE;
    VkPipeline pipe = VK_NULL_HANDLE;
    VkDescriptorPool dpool = VK_NULL_HANDLE;
    VkBuffer buf = VK_NULL_HANDLE;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    VkPhysicalDevice *pds = NULL;

    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "vk_submit_latency",
                              .apiVersion = VK_API_VERSION_1_0 };
    VkInstanceCreateInfo ici = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app };
    CHECK("vkCreateInstance", p_vkCreateInstance(&ici, NULL, &inst));

#define IFN(n) p_##n = (PFN_##n)p_vkGetInstanceProcAddr(inst, #n)
    IFN(vkDestroyInstance); IFN(vkEnumeratePhysicalDevices); IFN(vkGetPhysicalDeviceProperties);
    IFN(vkGetPhysicalDeviceQueueFamilyProperties); IFN(vkGetPhysicalDeviceMemoryProperties);
    IFN(vkCreateDevice); IFN(vkGetDeviceProcAddr);

    uint32_t npd = 0;
    CHECK("vkEnumeratePhysicalDevices", p_vkEnumeratePhysicalDevices(inst, &npd, NULL));
    if (npd == 0) { rc = fail("vkEnumeratePhysicalDevices", "no Vulkan physical devices (no usable ICD?)", 0); goto out; }
    pds = calloc(npd, sizeof(*pds));
    if (!pds) { rc = fail("alloc", "out of memory", 0); goto out; }
    CHECK("vkEnumeratePhysicalDevices", p_vkEnumeratePhysicalDevices(inst, &npd, pds));

    if (o.list) {
        printf("{\"tool\":\"vk_submit_latency\",\"devices\":[");
        for (uint32_t i = 0; i < npd; i++) {
            VkPhysicalDeviceProperties p;
            p_vkGetPhysicalDeviceProperties(pds[i], &p);
            printf("%s", i ? "," : "");
            print_device_json(&p);
        }
        printf("]}\n");
        goto out;
    }

    uint32_t sel = 0;
    if (o.device >= 0) {
        if ((uint32_t)o.device >= npd) { rc = fail("select_device", "--device index out of range", o.device); goto out; }
        sel = (uint32_t)o.device;
    } else {
        for (uint32_t i = 0; i < npd; i++) {
            VkPhysicalDeviceProperties p;
            p_vkGetPhysicalDeviceProperties(pds[i], &p);
            if (p.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU) { sel = i; break; }
        }
    }
    VkPhysicalDevice pd = pds[sel];
    VkPhysicalDeviceProperties props;
    p_vkGetPhysicalDeviceProperties(pd, &props);

    if (o.icd_name) {
        printf("{\"tool\":\"vk_submit_latency\",\"device\":");
        print_device_json(&props);
        printf("}\n");
        goto out;
    }

    uint32_t nq = 0;
    p_vkGetPhysicalDeviceQueueFamilyProperties(pd, &nq, NULL);
    VkQueueFamilyProperties *qf = calloc(nq ? nq : 1, sizeof(*qf));
    if (!qf) { rc = fail("alloc", "out of memory", 0); goto out; }
    p_vkGetPhysicalDeviceQueueFamilyProperties(pd, &nq, qf);
    uint32_t qfi = UINT32_MAX;
    for (uint32_t i = 0; i < nq; i++)
        if (qf[i].queueFlags & VK_QUEUE_COMPUTE_BIT) { qfi = i; break; }
    free(qf);
    if (qfi == UINT32_MAX) { rc = fail("queue_family", "no compute queue family", 0); goto out; }

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qci = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = qfi,
                                    .queueCount = 1, .pQueuePriorities = &prio };
    VkDeviceCreateInfo dci = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1, .pQueueCreateInfos = &qci };
    CHECK("vkCreateDevice", p_vkCreateDevice(pd, &dci, NULL, &dev));

#define DFN(n) p_##n = (PFN_##n)p_vkGetDeviceProcAddr(dev, #n)
    DFN(vkGetDeviceQueue); DFN(vkCreateCommandPool); DFN(vkDestroyCommandPool); DFN(vkAllocateCommandBuffers);
    DFN(vkBeginCommandBuffer); DFN(vkEndCommandBuffer); DFN(vkCreateFence); DFN(vkDestroyFence);
    DFN(vkResetFences); DFN(vkWaitForFences); DFN(vkQueueSubmit); DFN(vkCreateShaderModule);
    DFN(vkDestroyShaderModule); DFN(vkCreateDescriptorSetLayout); DFN(vkDestroyDescriptorSetLayout);
    DFN(vkCreatePipelineLayout); DFN(vkDestroyPipelineLayout); DFN(vkCreateComputePipelines);
    DFN(vkDestroyPipeline); DFN(vkCreateDescriptorPool); DFN(vkDestroyDescriptorPool);
    DFN(vkAllocateDescriptorSets); DFN(vkUpdateDescriptorSets); DFN(vkCreateBuffer); DFN(vkDestroyBuffer);
    DFN(vkGetBufferMemoryRequirements); DFN(vkAllocateMemory); DFN(vkFreeMemory); DFN(vkMapMemory);
    DFN(vkUnmapMemory); DFN(vkBindBufferMemory); DFN(vkCmdBindPipeline); DFN(vkCmdBindDescriptorSets);
    DFN(vkCmdDispatch); DFN(vkCmdPipelineBarrier); DFN(vkDeviceWaitIdle);
    DFN(vkDestroyDevice);

    VkQueue queue;
    p_vkGetDeviceQueue(dev, qfi, 0, &queue);

    VkCommandPoolCreateInfo cpci = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .queueFamilyIndex = qfi };
    CHECK("vkCreateCommandPool", p_vkCreateCommandPool(dev, &cpci, NULL, &pool));
    VkCommandBuffer cbs[2];
    VkCommandBufferAllocateInfo cbai = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool,
                                         .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 2 };
    CHECK("vkAllocateCommandBuffers", p_vkAllocateCommandBuffers(dev, &cbai, cbs));
    VkFenceCreateInfo fci = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    CHECK("vkCreateFence", p_vkCreateFence(dev, &fci, NULL, &fence));

    VkCommandBufferBeginInfo cbbi = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
    /* cbs[0]: empty */
    CHECK("vkBeginCommandBuffer", p_vkBeginCommandBuffer(cbs[0], &cbbi));
    CHECK("vkEndCommandBuffer", p_vkEndCommandBuffer(cbs[0]));

    if (o.do_compute) {
        if ((uint64_t)o.groups > props.limits.maxComputeWorkGroupCount[0]) {
            rc = fail("limits", "compute groups exceed maxComputeWorkGroupCount[0]", 0);
            goto out;
        }
        VkDeviceSize bytes = (VkDeviceSize)o.groups * 64 * sizeof(uint32_t);
        if (bytes > props.limits.maxStorageBufferRange) {
            rc = fail("limits", "storage buffer size exceeds maxStorageBufferRange", 0);
            goto out;
        }
        VkBufferCreateInfo bci = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = bytes,
                                   .usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, .sharingMode = VK_SHARING_MODE_EXCLUSIVE };
        CHECK("vkCreateBuffer", p_vkCreateBuffer(dev, &bci, NULL, &buf));
        VkMemoryRequirements mr;
        p_vkGetBufferMemoryRequirements(dev, buf, &mr);
        VkPhysicalDeviceMemoryProperties mp;
        p_vkGetPhysicalDeviceMemoryProperties(pd, &mp);
        uint32_t mt = find_host_memtype(&mp, mr.memoryTypeBits);
        if (mt == UINT32_MAX) { rc = fail("memory_type", "no host-visible coherent memory type", 0); goto out; }
        VkMemoryAllocateInfo mai = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = mr.size, .memoryTypeIndex = mt };
        CHECK("vkAllocateMemory", p_vkAllocateMemory(dev, &mai, NULL, &mem));
        CHECK("vkBindBufferMemory", p_vkBindBufferMemory(dev, buf, mem, 0));
        void *mapped = NULL;
        CHECK("vkMapMemory", p_vkMapMemory(dev, mem, 0, mr.size, 0, &mapped));
        memset(mapped, 0, (size_t)mr.size);
        p_vkUnmapMemory(dev, mem);

        VkShaderModuleCreateInfo smci = { .sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
                                          .codeSize = sizeof(latency_spv), .pCode = latency_spv };
        CHECK("vkCreateShaderModule", p_vkCreateShaderModule(dev, &smci, NULL, &sm));
        VkDescriptorSetLayoutBinding b = { .binding = 0, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
                                           .descriptorCount = 1, .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT };
        VkDescriptorSetLayoutCreateInfo dslci = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
                                                  .bindingCount = 1, .pBindings = &b };
        CHECK("vkCreateDescriptorSetLayout", p_vkCreateDescriptorSetLayout(dev, &dslci, NULL, &dsl));
        VkPipelineLayoutCreateInfo plci = { .sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
                                            .setLayoutCount = 1, .pSetLayouts = &dsl };
        CHECK("vkCreatePipelineLayout", p_vkCreatePipelineLayout(dev, &plci, NULL, &pl));
        VkComputePipelineCreateInfo cpi = { .sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, .layout = pl,
            .stage = { .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_COMPUTE_BIT,
                       .module = sm, .pName = "main" } };
        CHECK("vkCreateComputePipelines", p_vkCreateComputePipelines(dev, VK_NULL_HANDLE, 1, &cpi, NULL, &pipe));
        VkDescriptorPoolSize ps = { .type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1 };
        VkDescriptorPoolCreateInfo dpci = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1,
                                            .poolSizeCount = 1, .pPoolSizes = &ps };
        CHECK("vkCreateDescriptorPool", p_vkCreateDescriptorPool(dev, &dpci, NULL, &dpool));
        VkDescriptorSet ds;
        VkDescriptorSetAllocateInfo dsai = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = dpool,
                                             .descriptorSetCount = 1, .pSetLayouts = &dsl };
        CHECK("vkAllocateDescriptorSets", p_vkAllocateDescriptorSets(dev, &dsai, &ds));
        VkDescriptorBufferInfo dbi = { .buffer = buf, .offset = 0, .range = VK_WHOLE_SIZE };
        VkWriteDescriptorSet w = { .sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = ds, .dstBinding = 0,
                                   .descriptorCount = 1, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &dbi };
        p_vkUpdateDescriptorSets(dev, 1, &w, 0, NULL);

        CHECK("vkBeginCommandBuffer", p_vkBeginCommandBuffer(cbs[1], &cbbi));
        p_vkCmdBindPipeline(cbs[1], VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
        p_vkCmdBindDescriptorSets(cbs[1], VK_PIPELINE_BIND_POINT_COMPUTE, pl, 0, 1, &ds, 0, NULL);
        p_vkCmdDispatch(cbs[1], (uint32_t)o.groups, 1, 1);
        VkMemoryBarrier mb = {
            .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
            .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT,
            .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT,
        };
        p_vkCmdPipelineBarrier(cbs[1],
                               VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                               VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                               0, 1, &mb, 0, NULL, 0, NULL);
        CHECK("vkEndCommandBuffer", p_vkEndCommandBuffer(cbs[1]));
    }

    /* Results are buffered so that a mid-run failure yields exactly one (error) JSON document. */
    char res_empty[1024] = "", res_compute[1024] = "";
    if (o.do_empty && (rc = run_mode(dev, queue, cbs[0], fence, "empty", o.warmup, o.iterations, res_empty, sizeof(res_empty), &in_flight_aborted))) goto out;
    if (o.do_compute && (rc = run_mode(dev, queue, cbs[1], fence, "compute", o.warmup, o.iterations, res_compute, sizeof(res_compute), &in_flight_aborted))) goto out;
    printf("{\"tool\":\"vk_submit_latency\",\"version\":\"" BENCH_VERSION "\",\"ok\":true,\"device\":");
    print_device_json(&props);
    printf(",\"queue_family\":%u,\"warmup\":%d,\"iterations\":%d,\"compute_groups\":%d,\"compute_invocations\":%d,\"results\":{%s%s%s}}\n",
           qfi, o.warmup, o.iterations, o.groups, o.groups * 64,
           res_empty, (o.do_empty && o.do_compute) ? "," : "", res_compute);
out:
    if (in_flight_aborted) {
        /* A submitted command buffer did not finish (e.g. VK_TIMEOUT / device hang): do not block
         * forever in vkDeviceWaitIdle or destroy Vulkan objects that may still be in flight. */
        free(pds);
        fflush(stdout);
        fflush(stderr);
        _exit(rc ? rc : 1);
    }
    if (dev) p_vkDeviceWaitIdle(dev);
    if (dpool) p_vkDestroyDescriptorPool(dev, dpool, NULL);
    if (pipe) p_vkDestroyPipeline(dev, pipe, NULL);
    if (pl) p_vkDestroyPipelineLayout(dev, pl, NULL);
    if (dsl) p_vkDestroyDescriptorSetLayout(dev, dsl, NULL);
    if (sm) p_vkDestroyShaderModule(dev, sm, NULL);
    if (buf) p_vkDestroyBuffer(dev, buf, NULL);
    if (mem) p_vkFreeMemory(dev, mem, NULL);
    if (fence) p_vkDestroyFence(dev, fence, NULL);
    if (pool) p_vkDestroyCommandPool(dev, pool, NULL);
    if (dev) p_vkDestroyDevice(dev, NULL);
    if (inst) p_vkDestroyInstance(inst, NULL);
    free(pds);
    /* libvulkan intentionally left loaded until exit */
    return rc;
}

#include "xhci.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "machine.h"
#include "pcie.h"

static int checks;
static int failures;

static void check(const char *name, int condition) {
    checks++;
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", name);
        failures++;
    }
}

static int16_t report_i16(const uint8_t *report, unsigned offset) {
    return (int16_t)((uint16_t)report[offset] | (uint16_t)report[offset + 1] << 8);
}

static int8_t report_i8(const uint8_t *report, unsigned offset) {
    return (int8_t)report[offset];
}

static void clear_reports(HvXhci *xhci) {
    pthread_mutex_lock(&xhci->mu);
    xhci->ms_rhead = xhci->ms_rtail = 0;
    pthread_mutex_unlock(&xhci->mu);
}

static void test_report_order(HvXhci *xhci) {
    clear_reports(xhci);

    hv_xhci_mouse(xhci, 120, -40, 3, -2);
    hv_xhci_mouse_buttons(xhci, 1);
    hv_xhci_mouse(xhci, -20, 10, -1, 2);
    hv_xhci_mouse_buttons(xhci, 0);

    check("motion/button sequence has three reports", xhci->ms_rtail - xhci->ms_rhead == 3);
    if (xhci->ms_rtail - xhci->ms_rhead != 3) return;

    const uint8_t *motion = xhci->ms_reports[0];
    const uint8_t *press = xhci->ms_reports[1];
    const uint8_t *release = xhci->ms_reports[2];
    check("motion report starts with no buttons", motion[0] == 0);
    check("motion X is preserved", report_i16(motion, 1) == 120);
    check("motion Y is preserved", report_i16(motion, 3) == -40);
    check("motion wheel is preserved", report_i8(motion, 5) == 3);
    check("motion pan is preserved", report_i8(motion, 6) == -2);
    check("button press is a separate report", press[0] == 1);
    check("motion after press keeps the button", press[0] == 1 && report_i16(press, 1) == -20 &&
                                             report_i16(press, 3) == 10 && report_i8(press, 5) == -1 &&
                                             report_i8(press, 6) == 2);
    check("button release is a separate report", release[0] == 0);
    check("button release has no inherited motion", report_i16(release, 1) == 0 && report_i16(release, 3) == 0);
}

static void test_report_bounds(HvXhci *xhci) {
    clear_reports(xhci);
    hv_xhci_mouse(xhci, 100000, -100000, 500, -500);

    uint64_t count = xhci->ms_rtail - xhci->ms_rhead;
    check("large report is split into bounded reports", count > 1 && count < HV_MS_REPORTS);
    int total_x = 0, total_y = 0, total_wheel = 0, total_pan = 0;
    for (uint64_t i = 0; i < count; i++) {
        const uint8_t *report = xhci->ms_reports[(xhci->ms_rhead + i) % HV_MS_REPORTS];
        int x = report_i16(report, 1), y = report_i16(report, 3);
        int wheel = report_i8(report, 5), pan = report_i8(report, 6);
        check("X stays within signed 16-bit report range", x >= -32767 && x <= 32767);
        check("Y stays within signed 16-bit report range", y >= -32767 && y <= 32767);
        check("wheel stays within signed 8-bit report range", wheel >= -127 && wheel <= 127);
        check("pan stays within signed 8-bit report range", pan >= -127 && pan <= 127);
        total_x += x;
        total_y += y;
        total_wheel += wheel;
        total_pan += pan;
    }
    check("split X preserves total", total_x == 100000);
    check("split Y preserves total", total_y == -100000);
    check("split wheel preserves total", total_wheel == 500);
    check("split pan preserves total", total_pan == -500);
}

static void test_mouse_ready_and_ports(HvXhci *xhci) {
    check("three USB ports are exposed", HV_XHCI_PORTS == 3);
    check("three HID devices are exposed", HV_XHCI_DEVICES == 3);
    check("keyboard port is connected", xhci->portsc[0] & (1u << 0));
    check("trackpad port is connected", xhci->portsc[1] & (1u << 0));
    check("mouse port is connected", xhci->portsc[2] & (1u << 0));
    check("mouse is not ready before guest endpoint setup", hv_xhci_mouse_ready(xhci) == 0);

    xhci->slots[1].dev = 2;
    xhci->slots[1].ep_running[2] = 1;
    hv_xhci_poll(xhci);
    check("mouse becomes ready after an interrupt endpoint is running", hv_xhci_mouse_ready(xhci) != 0);
    xhci->slots[1].ep_running[2] = 0;
    hv_xhci_poll(xhci);
    check("mouse stops being ready when its endpoint stops", hv_xhci_mouse_ready(xhci) == 0);
}

int main(void) {
    static HvMachine machine;
    if (hv_machine_init(&machine, 1 << 20) != 0) {
        fprintf(stderr, "machine init failed\n");
        return 1;
    }
    HvPcie *bus = hv_pcie_create(&machine, NULL, 0x10000000, 0x100000, 0x20000000, 0x1000000, 0);
    HvXhci *xhci = bus ? hv_xhci_create(&machine, bus) : NULL;
    if (!xhci) {
        fprintf(stderr, "xHCI init failed\n");
        hv_machine_free(&machine);
        free(bus);
        return 1;
    }

    test_mouse_ready_and_ports(xhci);
    test_report_order(xhci);
    test_report_bounds(xhci);

    pthread_mutex_destroy(&xhci->mu);
    free(xhci);
    free(bus);
    hv_machine_free(&machine);
    printf("xHCI mouse: %d checks, %d failures\n", checks, failures);
    return failures != 0;
}

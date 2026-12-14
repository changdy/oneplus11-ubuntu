// SPDX-License-Identifier: GPL-2.0-only
// Virtual test battery for QEMU virt only. No GLINK or PMIC hardware access.
#include <linux/module.h>
#include <linux/power_supply.h>
#include <linux/of.h>
#include <linux/mutex.h>
#include <linux/workqueue.h>

static unsigned int soc=85;
module_param(soc,uint,0644);
static int events;
module_param(events,int,0444);
static struct power_supply *psy;
static struct qcom_battmgr {
    struct { bool charge_inhibited, charge_state_valid; } oplus;
    struct { unsigned int percent; } status;
    struct { unsigned int charge_ctrl_start, charge_ctrl_end; } info;
    struct delayed_work charge_control_work;
    struct mutex lock;
    int variant;
    bool service_up;
} data;
enum { OPLUS_BATTMGR_SM8550=1,BATTMGR_BAT_PROPERTY_GET,BATTMGR_BAT_PROPERTY_SET,BATT_CAPACITY,OPLUS_SM8550_BATT_CHG_EN };
static int qcom_battmgr_request_property(struct qcom_battmgr *b,int op,int prop,int val) {
    if(op==BATTMGR_BAT_PROPERTY_GET && prop==BATT_CAPACITY){
        b->status.percent=soc;
        return 0;
    }
    if(op==BATTMGR_BAT_PROPERTY_SET && prop==OPLUS_SM8550_BATT_CHG_EN){
        events++;
        return 0;
    }
    return -EINVAL;
}
#include "thresholds.inc"
static int qcom_battmgr_set_charge_control(struct qcom_battmgr *b,u32 target,u32 delta) {
    return qcom_battmgr_sm8550_charge_control(b,target-delta,target);
}
#include "setters.inc"
static void poll_worker(struct work_struct *w) {}
static enum power_supply_property props[] = {
    POWER_SUPPLY_PROP_STATUS, POWER_SUPPLY_PROP_PRESENT, POWER_SUPPLY_PROP_CAPACITY,
    POWER_SUPPLY_PROP_TECHNOLOGY, POWER_SUPPLY_PROP_ENERGY_FULL,
    POWER_SUPPLY_PROP_ENERGY_NOW, POWER_SUPPLY_PROP_VOLTAGE_NOW,
    POWER_SUPPLY_PROP_CHARGE_CONTROL_START_THRESHOLD,
    POWER_SUPPLY_PROP_CHARGE_CONTROL_END_THRESHOLD
};
static int getval(struct power_supply *p,enum power_supply_property a,union power_supply_propval *v) {
    switch(a) {
    case POWER_SUPPLY_PROP_STATUS:
        mutex_lock(&data.lock);
        if(data.info.charge_ctrl_end)
            qcom_battmgr_sm8550_charge_control(&data,data.info.charge_ctrl_start,data.info.charge_ctrl_end);
        v->intval=data.oplus.charge_inhibited?POWER_SUPPLY_STATUS_NOT_CHARGING:POWER_SUPPLY_STATUS_CHARGING;
        mutex_unlock(&data.lock);
        break;
    case POWER_SUPPLY_PROP_PRESENT:v->intval=1;break;
    case POWER_SUPPLY_PROP_TECHNOLOGY:v->intval=POWER_SUPPLY_TECHNOLOGY_LION;break;
    case POWER_SUPPLY_PROP_ENERGY_FULL:v->intval=20000000;break;
    case POWER_SUPPLY_PROP_ENERGY_NOW:v->intval=soc*200000;break;
    case POWER_SUPPLY_PROP_VOLTAGE_NOW:v->intval=8000000;break;
    case POWER_SUPPLY_PROP_CAPACITY:v->intval=soc;break;
    case POWER_SUPPLY_PROP_CHARGE_CONTROL_START_THRESHOLD:v->intval=data.info.charge_ctrl_start;break;
    case POWER_SUPPLY_PROP_CHARGE_CONTROL_END_THRESHOLD:v->intval=data.info.charge_ctrl_end;break;
    default:return -EINVAL;
    }
    return 0;
}
static const struct power_supply_desc desc={
    .name="qcom-battmgr-bat", .type=POWER_SUPPLY_TYPE_BATTERY, .properties=props,
    .num_properties=ARRAY_SIZE(props), .get_property=getval,
    .set_property=qcom_battmgr_bat_set_property, .property_is_writeable=qcom_battmgr_bat_is_writeable,
};
static int __init simulate(void) {
    struct power_supply_config cfg={.drv_data=&data};
    if (!of_machine_is_compatible("linux,dummy-virt") || of_machine_is_compatible("oneplus,salami")) return -ENODEV;
    data.service_up=true;
    data.variant=OPLUS_BATTMGR_SM8550;
    INIT_DELAYED_WORK(&data.charge_control_work,poll_worker);
    mutex_init(&data.lock);
    psy=power_supply_register(NULL,&desc,&cfg);
    return PTR_ERR_OR_ZERO(psy);
}
static void __exit end_test(void) {
    power_supply_unregister(psy);
    cancel_delayed_work_sync(&data.charge_control_work);
}
module_init(simulate);
module_exit(end_test);
MODULE_LICENSE("GPL");

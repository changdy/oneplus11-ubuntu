// Local state-machine check only. Hardware, timers and locks are simulated.
#include <stdbool.h>
#include <errno.h>
#include <stdio.h>
#include <sys/types.h>
#include <string.h>
#include <assert.h>
#define __must_hold(x)
#define trace_usb_gadget_connect(g,r)
#define trace_usb_gadget_disconnect(g,r)
#define mutex_lock(x)
#define mutex_unlock(x)
#define dev_err(...)
#define device_lock(x)
#define device_unlock(x)
#define container_of(d,t,m) ((struct usb_udc *)(d))
#define sysfs_streq(x,y) (strcmp((x),(y))==0)
struct device { int dummy; };
struct device_attribute;
struct usb_udc;
struct usb_gadget;
struct driver { void (*disconnect)(struct usb_gadget*); };
struct ops { int (*pullup)(struct usb_gadget*,int); int (*udc_start)(struct usb_gadget*,struct driver*); void (*udc_stop)(struct usb_gadget*); };
struct usb_gadget { struct ops *ops; struct usb_udc *udc; bool connected,deactivated; };
struct usb_udc { struct device dev; struct driver *driver; struct usb_gadget *gadget; bool allow_connect,started; };
static int usb_gadget_connect_locked(struct usb_gadget *gadget)
	__must_hold(&gadget->udc->connect_lock)
{
	int ret = 0;

	if (!gadget->ops->pullup) {
		ret = -EOPNOTSUPP;
		goto out;
	}

	if (gadget->connected)
		goto out;

	if (gadget->deactivated || !gadget->udc->allow_connect || !gadget->udc->started) {
		/*
		 * If the gadget isn't usable (because it is deactivated,
		 * unbound, or not yet started), we only save the new state.
		 * The gadget will be connected automatically when it is
		 * activated/bound/started.
		 */
		gadget->connected = true;
		goto out;
	}

	ret = gadget->ops->pullup(gadget, 1);
	if (!ret)
		gadget->connected = 1;

out:
	trace_usb_gadget_connect(gadget, ret);

	return ret;
}
static int usb_gadget_disconnect_locked(struct usb_gadget *gadget)
	__must_hold(&gadget->udc->connect_lock)
{
	int ret = 0;

	if (!gadget->ops->pullup) {
		ret = -EOPNOTSUPP;
		goto out;
	}

	if (!gadget->connected)
		goto out;

	if (gadget->deactivated || !gadget->udc->started) {
		/*
		 * If gadget is deactivated we only save new state.
		 * Gadget will stay disconnected after activation.
		 */
		gadget->connected = false;
		goto out;
	}

	ret = gadget->ops->pullup(gadget, 0);
	if (!ret)
		gadget->connected = 0;

	mutex_lock(&udc_lock);
	if (gadget->udc->driver)
		gadget->udc->driver->disconnect(gadget);
	mutex_unlock(&udc_lock);

out:
	trace_usb_gadget_disconnect(gadget, ret);

	return ret;
}
static inline int usb_gadget_udc_start_locked(struct usb_udc *udc)
	__must_hold(&udc->connect_lock)
{
	int ret;

	if (udc->started) {
		dev_err(&udc->dev, "UDC had already started\n");
		return -EBUSY;
	}

	ret = udc->gadget->ops->udc_start(udc->gadget, udc->driver);
	if (!ret)
		udc->started = true;

	return ret;
}
static inline void usb_gadget_udc_stop_locked(struct usb_udc *udc)
	__must_hold(&udc->connect_lock)
{
	if (!udc->started) {
		dev_err(&udc->dev, "UDC had already stopped\n");
		return;
	}

	udc->gadget->ops->udc_stop(udc->gadget);
	udc->started = false;
}
static ssize_t soft_connect_store(struct device *dev,
		struct device_attribute *attr, const char *buf, size_t n)
{
	struct usb_udc		*udc = container_of(dev, struct usb_udc, dev);
	ssize_t			ret;

	device_lock(&udc->gadget->dev);
	if (!udc->driver) {
		dev_err(dev, "soft-connect without a gadget driver\n");
		ret = -EOPNOTSUPP;
		goto out;
	}

	if (sysfs_streq(buf, "connect")) {
		mutex_lock(&udc->connect_lock);
		usb_gadget_udc_start_locked(udc);
		usb_gadget_connect_locked(udc->gadget);
		mutex_unlock(&udc->connect_lock);
	} else if (sysfs_streq(buf, "disconnect")) {
		mutex_lock(&udc->connect_lock);
		usb_gadget_disconnect_locked(udc->gadget);
		usb_gadget_udc_stop_locked(udc);
		mutex_unlock(&udc->connect_lock);
	} else {
		dev_err(dev, "unsupported command '%s'\n", buf);
		ret = -EINVAL;
		goto out;
	}

	ret = n;
out:
	device_unlock(&udc->gadget->dev);
	return ret;
}
static int down_status,ups,downs;
static void noop(struct usb_gadget *g) {}
static int start(struct usb_gadget *g, struct driver *d) {return 0;}
static int pull(struct usb_gadget *g, int on) { if(on) {ups++;return 0;} downs++;return down_status; }
static void run(int fault){
 struct driver drv={noop}; struct ops op={pull,start,noop};
 struct usb_udc u={.driver=&drv,.allow_connect=true,.started=true};
 struct usb_gadget g={.ops=&op,.udc=&u,.connected=true}; u.gadget=&g;
 ups=downs=0;
 for(int i=1;i<=(fault?2:1);i++){
  down_status=i==1?fault:0;
  int a=soft_connect_store(&u.dev,NULL,"disconnect",10);
  int flag=g.connected;
  int b=soft_connect_store(&u.dev,NULL,"connect",7);
  printf("initial_failure=%d cycle=%d disconnect_result=%d disconnect_write=%d connected_flag_after_disconnect=%d connect_write=%d pullup_on_calls_total=%d\n",fault,i,down_status,a,flag,b,ups);
  assert(a==10 && b==7 && flag==(down_status!=0) && g.connected && u.started && ups==(down_status==0) && downs==i);
 }
}
int main(){run(0);run(-ETIMEDOUT);puts("PASS simulated UDC state transitions only");}

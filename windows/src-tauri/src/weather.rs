// SPDX-License-Identifier: GPL-3.0-or-later

#[tauri::command]
pub async fn weather_location(app: tauri::AppHandle) -> Result<(f64, f64), String> {
    #[cfg(windows)]
    {
        use windows::Devices::Geolocation::{GeolocationAccessStatus, Geolocator};
        use windows::Foundation::TimeSpan;

        let (send, receive) = std::sync::mpsc::channel();
        app.run_on_main_thread(move || {
            let _ = send.send(Geolocator::RequestAccessAsync());
        })
        .map_err(|error| error.to_string())?;
        tauri::async_runtime::spawn_blocking(move || {
            let access = receive
                .recv_timeout(std::time::Duration::from_secs(5))
                .map_err(|error| error.to_string())?
                .and_then(|operation| operation.join())
                .map_err(|error| error.to_string())?;
            if access != GeolocationAccessStatus::Allowed {
                return Err("Location access was not granted".into());
            }
            let point = (|| -> windows::core::Result<_> {
                let locator = Geolocator::new()?;
                locator
                    .SetDesiredAccuracy(windows::Devices::Geolocation::PositionAccuracy::Default)?;
                locator
                    .GetGeopositionAsyncWithAgeAndTimeout(
                        TimeSpan {
                            Duration: 3_000_000_000,
                        },
                        TimeSpan {
                            Duration: 150_000_000,
                        },
                    )?
                    .join()?
                    .Coordinate()?
                    .Point()?
                    .Position()
            })()
            .map_err(|error| error.to_string())?;
            Ok((point.Latitude, point.Longitude))
        })
        .await
        .map_err(|error| error.to_string())?
    }
    #[cfg(target_os = "linux")]
    {
        let _ = app;
        tauri::async_runtime::spawn_blocking(|| linux_location().map_err(|error| error.to_string()))
            .await
            .map_err(|error| error.to_string())?
    }
}

#[cfg(target_os = "linux")]
fn linux_location() -> Result<(f64, f64), Box<dyn std::error::Error>> {
    use std::time::{Duration, Instant};
    use zbus::blocking::{Connection, Proxy};
    use zbus::zvariant::OwnedObjectPath;

    const SERVICE: &str = "org.freedesktop.GeoClue2";
    let connection = Connection::system()?;
    let manager = Proxy::new(
        &connection,
        SERVICE,
        "/org/freedesktop/GeoClue2/Manager",
        "org.freedesktop.GeoClue2.Manager",
    )?;
    let path: OwnedObjectPath = manager.call("GetClient", &())?;
    let client = zbus::blocking::proxy::Builder::<Proxy<'_>>::new(&connection)
        .destination(SERVICE)?
        .path(path.clone())?
        .interface("org.freedesktop.GeoClue2.Client")?
        .cache_properties(zbus::proxy::CacheProperties::No)
        .build()?;
    let result = (|| {
        client.set_property("DesktopId", "Openbar")?;
        client.set_property("RequestedAccuracyLevel", 4u32)?;
        client.call::<_, _, ()>("Start", &())?;
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            let location: OwnedObjectPath = client.get_property("Location")?;
            if location.as_str() != "/" {
                let location = Proxy::new(
                    &connection,
                    SERVICE,
                    location,
                    "org.freedesktop.GeoClue2.Location",
                )?;
                return Ok((
                    location.get_property("Latitude")?,
                    location.get_property("Longitude")?,
                ));
            }
            if Instant::now() >= deadline {
                return Err("GeoClue did not return a location".into());
            }
            std::thread::sleep(Duration::from_millis(250));
        }
    })();
    let _ = client.call::<_, _, ()>("Stop", &());
    let _ = manager.call::<_, _, ()>("DeleteClient", &(path,));
    result
}

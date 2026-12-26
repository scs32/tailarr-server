# Tailarr Edge

Tailarr Edge is an app for a machine at home that's always on, like a NAS. It takes the
movies and shows from your Tailarr server and shares them with your TVs, players and
computers. For now, those need Tailscale, too.

## What you need

- A free Tailscale account. Turn on HTTPS certificates there: go to
  <https://login.tailscale.com/admin/dns>, find HTTPS Certificates and turn it on.
- Your own laptop or phone, signed in to Tailscale with that account.
- An app that can run a setup file (Docker Compose), such as TrueNAS, Unraid or Portainer.

If you already have a Tailarr server, start there: go to Storage and add an Edge. You get
a key for Tailscale and a setup code.

## Which file

| setup file | what it's for |
|---|---|
| [tailarr-edge.yml](tailarr-edge.yml) | This is the one you want. |
| [tailarr-edge-store.yml](tailarr-edge-store.yml) | Only stores files, on the disk of the machine that runs it. Tailarr can't set it up for you yet, so most people don't need it. |

## Set it up

1. Copy the setup file. You don't need to change anything in it, but you can:

   | in the file | what it's for |
   |---|---|
   | `${TAILARR_EDGE_HOSTNAME:-tailarr-storage-edge}` | The name of your Edge. Replace all of it with a name like `living-room`. Use lowercase letters, numbers and dashes. |
   | `${TS_AUTHKEY:-}` | If Tailarr gave you a key for Tailscale, replace this with the key. |
   | `${TAILARR_CONTROLLER_URL:-}` | If Tailarr gave you a setup code, replace this with the Tailscale address of your Tailarr server, such as `http://100.x.y.z:8080`. |

2. On the machine that will run it, open TrueNAS, Unraid, Portainer or a similar app. Add
   a custom app and paste the file. It may be called Custom app, Stack or Compose.
3. Start it. Then look in the log for your setup code.

In that app, look for Logs. Tailarr Edge has several parts, and you need what two of them
say:

- **tailscale:** It shows a link. Open it and sign in to Tailscale. If you put a key in
  the file, there's no link.
- **edge:** It shows the address of your Edge's page and your setup code. This can take a
  few minutes. If something is missing, it says what. It looks like this:

  > This Edge is new. To set it up, open https://living-room.example-tailnet.ts.net/ and
  > enter this code: K7QM-4XRA. It works for one hour.

Open that page on your own laptop or phone and enter the code. If you added this Edge from
Tailarr, use the code shown there. This makes you the owner. Only you will be able to
change this Edge.

Code doesn't work? Restart Tailarr Edge. It writes a new code to its log.

## Update it, or replace an old setup file

Each setup file belongs to one version of Tailarr Edge. To update, use the new file.
Everything you set up stays the same if you do it like this:

1. Save a copy of your old setup file.
2. Open the app where you installed Tailarr Edge, and edit the one that's already there.
   Don't add a new one. It would start empty.
3. Replace the old setup file with the new one, and copy your own values over: the name,
   the address of your Tailarr server, and any folders you changed. You don't need a new
   key for Tailscale. Then save. In Unraid, also choose Compose Up.
4. If nobody owns your Edge yet, there's a setup code in the log of edge. Open the page
   and enter it. Until then your Edge keeps working, but nobody can change it.

## Go back to an older version

Put your old setup file back, all of it. Don't change only the version after `image:`.

⚠️ Older versions have no owner. If your old setup file has no part called `helper`, anyone
in your Tailscale network can change that Edge's libraries on its page (port 8080).

## Technical details

- Tailarr Edge opens nothing to your home network. Everything goes through Tailscale, so
  the setup file has no `ports:`.
- Don't turn on Tailscale Serve for it. Serve would block the page.
- `tailarr-edge-store.yml` runs Garage, which speaks S3, on port 3900. Its part that writes
  the setup code to the log is called **store**. The volumes `tailarr-store-root`,
  `tailarr-store-meta` and `tailarr-store-data` belong together. Back them up and restore
  them together, or your files can't be found anymore.

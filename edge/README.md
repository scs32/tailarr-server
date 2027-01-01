# Tailarr Edge

Tailarr Edge is an app for a machine at home that's always on, like a NAS. It takes the
movies and shows from your Tailarr server and shares them with your TVs, players and
computers. Those need Tailscale, too, unless you turn on sharing at home.

It can also store movies and shows on its own disk. That's off at first, and you don't need
it if you only want to play.

## What you need

- A free Tailscale account. Turn on HTTPS certificates there: go to
  <https://login.tailscale.com/admin/dns>, find HTTPS Certificates and turn it on.
- Your own laptop or phone, signed in to Tailscale with that account.
- An app that can run a setup file (Docker Compose), such as TrueNAS, Unraid or Portainer.
- Only if you want to store movies and shows on this machine: one empty folder on a disk
  inside it. Don't use a network drive or a USB stick.

If you already have a Tailarr server, set up your Edge first. How to connect the two is
below.

## Set it up

1. Copy the setup file, [tailarr-edge.yml](tailarr-edge.yml). You don't need to change anything in it, but you can:

   | in the file | what it's for |
   |---|---|
   | `${TAILARR_EDGE_HOSTNAME:-tailarr-storage-edge}` | The name of your Edge. Replace all of it with a name like `living-room`. Use lowercase letters, numbers and dashes. |
   | `${TS_AUTHKEY:-}` | Leave it as it is. You sign in with a link instead. Only if Tailarr gave you a Tailscale auth key for this Edge, replace this with the key. |
   | `${TAILARR_CONTROLLER_URL:-}` | Leave it as it is. You enter the address on your Edge's page. Only if Tailarr gave you a first-run setup key for this Edge, replace this with the Tailscale address of your Tailarr server, such as `http://100.x.y.z:8080`. |
   | `${TAILARR_STORE_DIR:-}` and `${TAILARR_STORE_DIR:-tailarr-edge-no-folder}` | Only if you want to store movies and shows here. Replace both with your empty folder, such as `/mnt/disk1/tailarr`. They're near the end, in the part called `storage`. |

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

Open that page on your own laptop or phone and enter the code. This makes you the owner.
Only you will be able to change this Edge.

Code doesn't work? Restart Tailarr Edge. It writes a new code to its log.

If Tailarr gave you a first-run setup key for this Edge, enter that key instead of the code.
It connects your Edge to Tailarr at the same time.

## Connect it to Tailarr

1. In Tailarr, go to Storage. Choose Add a place, then Add an Edge. It shows the address of
   your Tailarr server and a code. The code works once.
2. On your Edge's page, open System and choose Connect to Tailarr. Enter both, and choose Connect.

In Tailscale, your Edge then belongs to Tailarr and not to your account. You stay its owner
on its page.

## Store movies and shows here

This is optional. Nothing is stored until you turn it on.

1. If you didn't put a folder in the setup file, do that first. Edit the app that's already
   there, and replace both values of the folder as shown above.
2. Open your Edge's page and choose Use this disk. After the first day, you'll find the same under
   System, Disk: Store files here.

There's only one copy of what you store here. If the disk dies, it's gone. That's fine for
movies you can download again, but don't keep your only copy of something here.

You can also make libraries of your own here, for files like home movies. TVs and computers at
home can open them when you turn on SMB at home, and you choose if they can add and change files.
You don't need a Tailarr server for that.

Already have movies on this machine? Make a library first. Then you can copy them into it with
Import files. Your old files stay where they are, so you need room for both.

Don't change the folder in the setup file later. Your Edge wouldn't find its files and
would say that the disk is missing. Nothing would be deleted: switch back to the old
folder, and your files are there again.

## Update it, or replace an old setup file

Your Edge has its own copy of the setup file, and an update of Tailarr doesn't change it.
Each setup file belongs to one version of Tailarr Edge. To update, use the new file.
Everything you set up stays the same if you do it like this:

1. Save a copy of your old setup file.
2. Open the app where you installed Tailarr Edge, and edit the one that's already there.
   Don't add a new one. It would start empty.
3. Replace the old setup file with the new one, and copy your own values over: the name,
   any folders you changed, and the address of your Tailarr server if it's in there. You
   don't need a new key for Tailscale. Then save. In Unraid, also choose Compose Up.
   If your old file has no part called `storage`, that part is new. It's off, and you can
   leave it as it is.
4. If you share at home, you have a second setup file, in an app of its own. Your Edge's
   page has the new one. Replace that file the same way.
5. If nobody owns your Edge yet, there's a setup code in the log of edge. Open the page
   and enter it. Until then your Edge keeps working, but nobody can change it.

## It keeps restarting, and its page doesn't open

This can happen with Docker 29.1.3, which Ubuntu 24.04 has, when your Edge was stopped by force
while it saved a file. Docker then stops each new start after about two seconds. Docker's own log
says `cannot delete running task`.

**So that it doesn't happen:** the setup file here has the line `init: true` against it. With that
line, an Edge started again in our tests with Docker 29.1.3. An older setup file doesn't have it.
Replace yours as described above. Or add only the line: in the part called `edge`, and also in
`storage` if you have that part, right below `image:` and with the same spaces in front.

**If your Edge is in this state now:** nobody has tried yet what helps then. This is what we
would try, in this order. After each step, wait a few minutes and open the page.

1. Replace the setup file as described above. The app then makes the part `edge` new.
2. Restart Docker, or the whole machine.

Don't delete the app or its volumes. What you set up is in there.

## Go back to an older version

Put your old setup file back, all of it. Don't change only the version after `image:`.

⚠️ Older versions have no owner. If your old setup file has no part called `helper`, anyone
in your Tailscale network can change that Edge's libraries on its page (port 8080).

⚠️ If your old setup file has no part called `storage`, what you stored on this machine
doesn't play. Nothing is deleted. It plays again when you put the new file back.

## Technical details

- Tailarr Edge opens nothing to your home network unless you turn on sharing at home. Then
  its page gives you a second setup file. It opens port 445 for SMB and nothing else. The
  setup files here have no `ports:`, and don't need any. If this machine has a public
  address, block port 445 there.
- If you share at home at the address of this machine, and it has Tailscale itself, devices
  with Tailscale that can reach it can open your files at its Tailscale address too. They
  need the same password.
- Don't turn on Tailscale Serve for it. Serve would block the page.
- Your movies and shows are stored in many small pieces, so you can't open them in the
  folder itself. Don't change anything in there.
